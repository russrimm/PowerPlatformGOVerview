# GOVerview: Power Platform and Copilot Studio governance review

`Invoke-PPCSReview.ps1` is one read-only PowerShell 7 script that reviews how well a Power Platform tenant is governed, Copilot Studio agents and Microsoft 365 Copilot settings included. It signs in as you, reads the tenant and writes a report that shows what to fix first, why, and who should do it: an HTML report, a Word report, a PowerPoint deck and CSV and JSON files. Run it before a customer review, a Center of Excellence cycle or an audit to see where you stand, and again later to see what changed. The repository is named PowerPlatformGOVerview.

[![The Summary of the sample report: Critical risk with 15 urgent fixes, the maturity band at 62 percent (Developing, up 4 points), a note that the run is Incomplete, and the columns how are we doing, what do I do (the first fix) and who does it](docs/sample-report/report-summary.png)](https://russrimm.github.io/PowerPlatformGOVerview/)

**See it before you run it.** The [screenshot walkthrough](https://russrimm.github.io/PowerPlatformGOVerview/) shows the whole output, page by page, with a note on what to look at first. The [interactive sample report](https://russrimm.github.io/PowerPlatformGOVerview/sample-report/report.html) opens the real report of a made-up tenant in your browser, and the [sample report folder](docs/sample-report/README.md) holds every file of that run. Every picture, name and number is made up.

**For** Power Platform admins and Center of Excellence leads, security and compliance reviewers, and Microsoft cloud solution architects. Leaders get a short executive overview that prints on one or two pages. [Which page answers which question, by role](docs/reading-guide.md).

> **Read-only. Not an official Microsoft product.** The script only reads and never changes your tenant. It is a personal creation of Russ Rimmerman (Principal Microsoft Cloud Solution Architect), built to help customers evaluate the current state of their overall Power Platform governance, and it is not supported by Microsoft. See [Is it safe to run this?](docs/security.md#is-it-safe-to-run-this) and the disclaimer at the top of the script.

| You need | |
|---|---|
| **An account** | A user account of the tenant you want to review with the **Power Platform Administrator** role. If your organization uses PIM, activate the role first. For an unattended run (a schedule or a pipeline) an application with a certificate or a secret can sign in instead ([Unattended sign-in as an application](docs/service-principal.md)); it reads only what it was given. Whatever the account or the application cannot read is reported as **Not verified**, never as a pass. |
| **PowerShell** | PowerShell 7 or later (the `pwsh` command). Windows PowerShell 5.1 is not supported ([install PowerShell 7](#installing-powershell-7)). No modules, no Office, no local administrator rights to run the script. |
| **Time** | A few minutes to set up. The run takes minutes for a small tenant and about an hour for 200 environments ([what it costs](#scan-limits-and-large-tenants)); `-Profile Quick` is a much shorter first look. |
| **Network** | Microsoft sign-in and the Microsoft APIs only ([which hosts](#data-handling-and-safety)). |

## Quick start in three steps

The steps are for Windows. On macOS or Linux, see [Supported platforms](#supported-platforms). The long version, with every option, is [Setup in detail](#setup-in-detail).

**1. Install PowerShell 7 (once).** PowerShell 7 or later is required. Windows PowerShell 5.1 is not supported: the script stops at once with a message that has the install command. PowerShell 7 installs next to Windows PowerShell and replaces nothing.

```powershell
winget install --id Microsoft.PowerShell --source winget
```

Then open **PowerShell 7** from the Start menu (the `pwsh` command). Other ways to install it, and macOS and Linux: [Installing PowerShell 7](#installing-powershell-7).

**2. Download the script and unblock it.**

```powershell
Invoke-WebRequest https://github.com/russrimm/PowerPlatformGOVerview/archive/refs/heads/main.zip -OutFile GOVerview.zip
Expand-Archive GOVerview.zip .
Set-Location .\PowerPlatformGOVerview-main
Unblock-File -LiteralPath .\Invoke-PPCSReview.ps1
```

Read the script before you run it. If PowerShell says that running scripts is disabled on this system, see [Setup in detail, step 3](#3-allow-the-downloaded-script-to-run-if-needed).

**3. Run it and sign in.**

```powershell
.\Invoke-PPCSReview.ps1 -TenantId contoso.onmicrosoft.com -OutputPath .\contoso-review -OpenReport
```

Replace `contoso.onmicrosoft.com` with the domain or the tenant ID of the tenant you want to review, and keep the `.\` at the start. Add `-Profile Quick` for a much shorter first look.

**The sign-in.** The script shows a short Microsoft sign-in step: an address and a one-time code that expires after a few minutes. Open the address in a browser, enter the code and sign in as an administrator of the tenant you want to review, then complete any MFA or consent prompts. The script keeps tokens in memory only and stores no password. Enter only a code that the script you just started shows you, and check the account and tenant it reports once you are signed in (`Signed in as <account>` and `Tenant <domain> (<tenant ID>)`).

**What happens next.** The console prints one line per step, then a RESULT block and a FILES block. RESULT starts with one word that says how far to trust the run (`OK`, `INCOMPLETE`, `FAILED` or `NOT RELIABLE`), and FILES lists every file, `report.html` first. The [walkthrough](https://russrimm.github.io/PowerPlatformGOVerview/#run) shows the console from start to finish.

**Something went wrong?** [Troubleshooting](docs/troubleshooting.md) starts with a decision tree for the first-run failures. **Finished?** [After the run](docs/after-the-run.md) says what to do with the results, in order.

## What you get

| File | What it is |
|---|---|
| `report.html` | The interactive report. It opens on the Summary (how the tenant is doing, what to fix first and who does it), has its pages in five groups, filters and search, and a print view, a dark theme and a narrow-screen layout. |
| `executive-overview.html` | One or two printed pages for leaders: the verdict, five key numbers, the urgent fixes, who has to act, the first dates and the decisions that are still open. |
| `drift-report.html` | What changed since the earlier runs of the same tenant. Written when earlier runs are found next to the output folder. |
| `report.docx`, `report.pptx` | The same results as a Word report and a PowerPoint deck with speaker notes. The script writes them itself, so no Office is needed. |
| `findings.csv`, `findings.json`, `run-summary.json`, `api-log.csv` | Every finding with its evidence, the scores, the run outcome and the log of every API call. |
| `owner-outreach.csv`, `workitems-azure-devops.csv`, `workitems-jira.csv` | Who to notify, and the open gaps as work items you can import into a tracker. |
| `evidence\*.csv` and the other data files | One CSV for each finding that has evidence, and the data behind each page. |

`-Format` chooses which documents to write (see [Choosing the report formats](#choosing-the-report-formats)); the CSV and JSON files are always written. Every file is listed in [Output files](#output-files).

## Access at a glance

The script only reads. A person signs in with delegated permissions; an unattended run signs in as an application with a certificate or a secret ([Unattended sign-in as an application](docs/service-principal.md)), which has to be given each access below on its own and reads only what it was given. Whatever the account or the application cannot read is **Not verified**, never a pass. The least access each source needs:

| Data source | Minimum access for a person | As an application (`-AuthMethod Certificate` or `ClientSecret`) | If it is missing |
|---|---|---|---|
| Power Platform API (inventory, environments, settings, governance, licensing, role assignments) | Power Platform Administrator or Global Administrator; the role assignments (preview) also need the `Authorization.Read` permission and the Power Platform role-based access control permission `Authorization.RoleAssignments.Read` | The **Power Platform reader** role on its service principal (role-based access control, preview), which also covers the role assignments: the API takes no application permissions | The affected checks are Not verified. |
| The legacy API (BAP: tenant settings, tenant isolation, data policies, Managed Environment settings) | Power Platform Administrator or Global Administrator | None: an application can call it only after a registration that gives it Power Platform Administrator permissions (not read-only), which this review does not ask for | Not verified for an application. Skip with `-SkipLegacyApis`. |
| Microsoft Graph (admin roles, Conditional Access, owners) | Global Reader or another directory reader role, plus delegated `Directory.Read.All`, `RoleManagement.Read.Directory` and `Policy.Read.All` with admin consent | The same three as application permissions with admin consent | Not verified. Skip with `-SkipEntra`. |
| Microsoft 365 Copilot settings (Graph, mostly beta) | A role that can read them (for example AI Administrator or Global Reader) and the Copilot-specific delegated permissions (including `Reports.Read.All` for the seat activity, which also needs an Entra role that can read usage reports), which the default sign-in client may not have consent for | Application permissions (listed in [docs\service-principal.md](docs/service-principal.md)), including `Reports.Read.All` for the seat activity and `CopilotCostManagement-Reports.Read.All` for the credits by funding class; the Cloud Policy settings and limited mode in Teams meetings accept a signed-in user only | Not verified. Skip with `-SkipM365Copilot` (or `-SkipSeatActivity` for the usage report only), or use your own app registration. |
| Dataverse, in each environment | A security role that can read the tables, typically System Administrator | An application user in the environment with a security role that can read the tables | That environment is Not verified. |

The full table is [Access required](#access-required), and [Permissions and consent](#permissions-and-consent) lists the permission each group of calls needs and the findings that depend on it.

## Common options

Add these to the run command. Skip switches reduce coverage; they do not grant access. Every parameter is in [Parameters](#parameters) and in `Get-Help .\Invoke-PPCSReview.ps1 -Full`.

| I want to | Add |
|---|---|
| Take a first look | `-Profile Quick` |
| Name the tenant, and the folder for the results | `-TenantId contoso.onmicrosoft.com -OutputPath .\contoso-review` |
| Put a customer name on the cover | `-CustomerName "Contoso"` |
| Write only some documents | `-Format Html`, `-Format Docx` or `-Format Html,Docx` |
| Compare with a previous run | `-BaselinePath .\PPCS-Review-20261101-090000` |
| Skip the Graph and Dataverse checks when I lack their permissions | `-SkipDataverse -SkipEntra` |
| Make a copy that is safer to share | `-Redact` (see [Sharing a report safely](#sharing-a-report-safely)) |
| Fail a pipeline on High or Critical gaps | `-FailOn High` (see [Running in a pipeline](#running-in-a-pipeline)) |

## What to do next

1. **Read the RESULT word and open `report.html`.** It opens on the Summary. Leaders get `executive-overview.html`.
2. **Check Appendix > Getting more coverage** when anything is Not verified. **Not verified** means the data could not be read, not that a control passed.
3. **Hand the fixes to their owners.** [After the run](docs/after-the-run.md) says what to do with the results, in order; the [reading guide by role](docs/reading-guide.md) says which page answers which question; the [glossary](docs/glossary.md) defines every term.

## Troubleshooting, contributing and license

- **Something went wrong?** [Troubleshooting](docs/troubleshooting.md) has a decision tree for the first-run failures and a table of symptoms; the [Troubleshooting](#troubleshooting) section below lists the usual causes.
- **Safe to run?** [Is it safe to run this?](docs/security.md#is-it-safe-to-run-this) answers it on one screen. To report a vulnerability, see [SECURITY.md](SECURITY.md).
- **Want to change something?** [CONTRIBUTING.md](CONTRIBUTING.md) has the ground rules, how to add a check and the checks to run before a pull request. The project is under the [MIT License](LICENSE); see [Contributing, license and contact](#contributing-license-and-contact).

## Contents

- **Run it:** [Quick start in three steps](#quick-start-in-three-steps) · [Common options](#common-options) · [Setup in detail](#setup-in-detail) · [Parameters](#parameters) · [Supported platforms](#supported-platforms) · [Access required](#access-required) · [Troubleshooting](#troubleshooting)
- **Use the results:** [What you get](#what-you-get) · [What to do next](#what-to-do-next) · [What you get, in detail](#what-you-get-in-detail) · [Output files](#output-files) · [Reading the report](#reading-the-report) · [After the run](docs/after-the-run.md) · [Reading guide by role](docs/reading-guide.md) · [Glossary](docs/glossary.md) · [Screenshot walkthrough](https://russrimm.github.io/PowerPlatformGOVerview/)
- **Trust it:** [Access at a glance](#access-at-a-glance) · [How a review runs](#how-a-review-runs) · [What it checks](#what-it-checks) · [What it does not check](#what-it-does-not-check) · [Data handling and safety](#data-handling-and-safety)
- **About it:** [What's new](#whats-new) · [Repository contents](#repository-contents) · [Related tools](#related-tools) · [Contributing, license and contact](#contributing-license-and-contact)

## Setup in detail

The three steps above, with every option. The steps are for Windows. On macOS or Linux, see [Supported platforms](#supported-platforms): extract the ZIP with your own tools, skip step 3 (`Unblock-File` and `Set-ExecutionPolicy` are Windows features) and use `/` in paths.

### 1. Check what you need

- **PowerShell 7 or later is required** (the `pwsh` command). Windows PowerShell 5.1 (`powershell.exe`, the one that comes with Windows) is not supported: the script stops at once with a message that has the install command. PowerShell 7 installs next to Windows PowerShell and does not replace it. If `pwsh` is not on the computer, see [Installing PowerShell 7](#installing-powershell-7), then open **PowerShell 7** from the Start menu. Use the current long-term-servicing release. See also [Supported platforms](#supported-platforms).
- **A user account in the tenant you want to review**, normally with the Power Platform Administrator role. Activate the role first if your organization uses Privileged Identity Management (PIM). See [Access required](#access-required) for the additional Microsoft Graph and Dataverse permissions. For an unattended run, an application with a certificate or a client secret can sign in instead: [Unattended sign-in as an application](docs/service-principal.md) has the setup.
- **Internet access** to Microsoft sign-in and the APIs listed under [Data handling and safety](#data-handling-and-safety), and a local folder where you can save the results.
- **An answer for your security team** if they ask: [Is it safe to run this?](docs/security.md#is-it-safe-to-run-this)

The default sign-in needs **no additional PowerShell modules**. You do not need to run PowerShell as a local Windows administrator to run the script; tenant permissions are separate from local administrator rights (installing PowerShell 7 with the MSI package does need them, see below).

#### Installing PowerShell 7

PowerShell 7 installs to its own folder (`C:\Program Files\PowerShell\7` for the MSI package) and runs side by side with Windows PowerShell 5.1: nothing is uninstalled or changed, and you start it with `pwsh`. The script refuses to start below PowerShell 7.0 (it checks the major version). The recommended release is the current long-term servicing (LTS) release, **PowerShell 7.6**, which Microsoft supports until 14 November 2028. The [support lifecycle](https://learn.microsoft.com/en-us/powershell/scripting/install/powershell-support-lifecycle) page lists 10 November 2026 as the end-of-support date of PowerShell 7.4 and of 7.5 (checked 16 December 2026). That date has passed, so 7.4 and 7.5 are out of support: move to 7.6. Microsoft supports PowerShell 7 on Windows 10 and 11 and on Windows Server 2016, 2019 and 2022 ([Migrating from Windows PowerShell 5.1 to PowerShell 7](https://learn.microsoft.com/en-us/powershell/scripting/whats-new/migrating-from-windows-powershell-51-to-powershell-7)). The details of every method are in [Install PowerShell 7 on Windows](https://learn.microsoft.com/en-us/powershell/scripting/install/installing-powershell-on-windows).

| Where | How | Good to know |
| --- | --- | --- |
| Windows 10 or 11 | `winget install --id Microsoft.PowerShell --source winget` | Microsoft recommends WinGet for Windows clients. It installs the MSIX package by default; add `--installer-type wix` for the MSI package. |
| Windows Server | The MSI package from the [PowerShell releases](https://github.com/PowerShell/PowerShell/releases/latest) (`PowerShell-<version>-win-x64.msi`) | Microsoft calls the MSI package the best choice for Windows Servers and enterprise deployment, and it needs administrator rights. WinGet is not available on Windows Server 2022 or earlier (Windows Server 2025 has it with Desktop Experience only). |
| A computer where you have no administrator rights, Server Core | The ZIP package (`PowerShell-<version>-win-x64.zip`): run `Unblock-File` on it, extract it to a folder you can write to, and run `pwsh.exe` from there | Any user can deploy the ZIP package. It does not add a Start menu entry or change the `PATH`, so start `pwsh.exe` by its full path. |
| macOS or Linux | See [macOS](https://learn.microsoft.com/en-us/powershell/scripting/install/installing-powershell-on-macos) and [Linux](https://learn.microsoft.com/en-us/powershell/scripting/install/installing-powershell-on-linux) | See [Supported platforms](#supported-platforms) for what was tested. The opt-in `MSCommerce` check is Windows only. |

Open a new window and run `pwsh`, then `$PSVersionTable.PSVersion`: the major version must be 7 or higher. If you cannot install anything on the computer, note that [Microsoft Learn](https://learn.microsoft.com/en-us/azure/cloud-shell/features) lists PowerShell 7.4 among the tools preinstalled in Azure Cloud Shell. That version passes the script's check, but this project has not run the script there, so Cloud Shell is not a tested way to run it.

### 2. Download and open the script folder

On this repository's GitHub page, select **Code > Download ZIP**, then right-click the downloaded ZIP in File Explorer and select **Extract All**. Open the extracted folder that contains `Invoke-PPCSReview.ps1`. Do not run it from inside the ZIP or double-click the script.

In PowerShell 7, change to that folder. Replace the example path below with your actual extracted folder path; keep the quotes if it contains spaces.

```powershell
Set-Location "C:\Users\YourName\Downloads\PowerPlatformGOVerview-main"
$PSVersionTable.PSVersion
Get-Item .\Invoke-PPCSReview.ps1
```

The version command should show a major version of **7 or higher**. If it shows 5.1, you are in Windows PowerShell: start `pwsh` (or open **PowerShell 7** from the Start menu) and run the commands again. `Get-Item` should show the script; if it says the file is missing, check the folder path before continuing.

The script carries its own copy of the framework checklist, so it also works when copied on its own. Leave the repository's `PPCS-Checklist.csv` beside it when using the ZIP download; that file takes precedence over the built-in copy. You do not need the Word or PowerPoint files to run a review.

### 3. Allow the downloaded script to run, if needed

Read the script before running it. On Windows, if you trust this downloaded copy, remove its downloaded-file block:

```powershell
Unblock-File -LiteralPath .\Invoke-PPCSReview.ps1
```

If PowerShell says **running scripts is disabled on this system**, and your organization's policy permits it, allow local scripts for this PowerShell window only:

```powershell
Set-ExecutionPolicy -Scope Process -ExecutionPolicy RemoteSigned
```

This setting ends when you close the window. It does not override an organization-managed execution policy. If the command is blocked by policy, ask your administrator for an approved way to run the script rather than changing machine-wide settings.

### 4. Run the review and sign in

Run this command in the same PowerShell window, replacing `contoso.onmicrosoft.com` with the tenant domain or tenant ID you want to review:

```powershell
.\Invoke-PPCSReview.ps1 -TenantId "contoso.onmicrosoft.com" -OpenReport
```

Keep the `.\` at the beginning: it tells PowerShell to run the script in the current folder. For a shorter first look add `-Profile Quick`; to add a customer name to the report cover, add `-CustomerName "Contoso"`. Parameters must be named: `.\Invoke-PPCSReview.ps1 .\out` is refused (write `-OutputPath .\out`).

The script shows a short Microsoft sign-in step: an address and a one-time code that expires after a few minutes. Open the address in your browser, enter the code, and sign in as an administrator of the tenant you want to review. Complete any required MFA or consent prompts. Only enter the code shown by the script you just started, and verify the account and tenant before approving sign-in. The one-time code is different for every run, so no example is printed here. When the sign-in is done the console says `Signed in as <account>` and `Tenant <domain> (<tenant ID>)`, so you can see at once if it is the wrong tenant. Keep the window open while it reads the tenant and runs the checks. The script reads tenant data; it does not change tenant settings.

**What you should see.** The lines below are an example from a test against a mocked network with 6 environments, shortened with `...`: your counts and times will differ. The `[n/N]` line of each step says how many findings it added, how many of those are Not verified and how long it took; a second line names the calls that failed and why. The [screenshot walkthrough](https://russrimm.github.io/PowerPlatformGOVerview/#run) shows the console from start to finish.

```
Invoke-PPCSReview 2.3.0 - read-only review of Power Platform and Copilot Studio.
It never changes your tenant. Not an official Microsoft product.
Started 21:39 | PowerShell 7.7.1 | Output: .\PPCS-Review-20261212-213919

Sign in
  ...  (the sign-in address and your one-time code appear here)
  Signed in as admin@contoso.onmicrosoft.com
  Tenant    contoso.onmicrosoft.com (5d2f7a1c-3b84-4e6d-9a10-c47e8b2f6d35)

Read the tenant
  Found 6 environments, 3 agents, 2 apps, 1 flow, 0 Power Pages sites (0.3 s)
  Plan: 31 steps. Skipped by switch: none.

Run the checks
[ 1/31] Environments ... 12 findings, 0.1 s
[ 3/31] Managed Environment settings ... 1 finding, 1 not verified, 0.0 s
...
[16/31] Copilot licenses (Graph) ... 1 finding, 1 not verified, 0.0 s
  1 of 1 call failed: Permission denied (403) x1.
...
  Dataverse checks read 5 of 6 environments; 1 refused or did not answer (HTTP 403 x1), so that environment is not covered.
  119 findings in 2.4 s: 17 fail, 11 warning, 39 pass, 41 info, 11 not verified.

RESULT  INCOMPLETE - 6 Critical or High checks could not be verified.
        Maturity: Developing (66%). Overall risk: Critical (8 urgent fixes and 11 high-risk fixes).
        Output folder: .\PPCS-Review-20261212-213919

  Most urgent
    Critical  3.5    Unmanaged developer environments (deprecation)
    Critical  4.1    Tenant-level data policy exists
    Critical  5.1    Conditional Access requires MFA for all apps or targets Power Platform
    ... and 16 more Critical or High gaps in the report.
...
FILES   .\PPCS-Review-20261212-213919    (finished in 16 s)
  report.html - open this first (it opens on the Summary)
  executive-overview.html - one page for leaders (overall risk: Critical)
  report.docx, report.pptx - the Word report and the PowerPoint deck, to edit and present
...
  This folder holds tenant data (people, environments, agents). Share only a copy made with -Redact.
```

**How long it takes** depends on the number of environments and on how fast the services answer. A full review makes about 190 calls plus about 34 for each environment, one after the other, so a small tenant takes minutes and 200 environments take about half an hour to an hour (the table under [Scan limits and large tenants](#scan-limits-and-large-tenants) has the measured call counts; the times in it are arithmetic, not a measurement). The console says what is coming: `Plan: 31 steps`, and when more than 25 environments will be scanned an estimate before the first one. `-Profile Quick` skips the Dataverse reads (about 31 of the roughly 34 calls a full review makes for each environment), the deep agent and flow scan, the usage analysis and the hand-off files, and writes the HTML report only, so it is much shorter. Nothing looks hung for long: a long step prints a progress line every 15 seconds.

### 5. Open and review the results

When the run finishes, PowerShell prints a **RESULT** block and a **FILES** block. RESULT starts with one word that says how far to trust the run: `OK`, `INCOMPLETE` (Critical or High checks could not be verified, or a scan limit cut a step short), `FAILED` (most calls failed, so no score is shown) or `NOT RELIABLE` (the inventory was empty or refused, so most checks had nothing to look at). It then gives the maturity (for reference only when the result is not reliable), the three most urgent gaps by severity, ID and title, and the Not verified findings grouped by cause with one thing to do for each. FILES names the output folder once and lists every file by relative name with `report.html` first, a `History:` line and a reminder that the folder holds tenant data. `-OpenReport` opens `report.html` (the other pages are listed under FILES). If it does not open, open the file from the folder FILES names. Word and PowerPoint are only needed to open `report.docx` and `report.pptx`, not to create them.

**Next, in order: [After the run](docs/after-the-run.md).** In short: read the RESULT word, open `executive-overview.html` for leaders and **Summary** in `report.html` for yourself, check **Appendix > Getting more coverage** when anything is Not verified, then hand the fixes to their owners. **Not verified** means data could not be read, not that a control passed. Review **Manual checks** for items that still need a person.

By default, the report and exports are saved in a new `PPCS-Review-<timestamp>` folder **under the folder you ran the command from**. To choose another location, add `-OutputPath "C:\Reports\Contoso-Review-20261120"` to the run command; use a new folder for each run to preserve earlier results (a folder that already holds files is refused unless you add `-Force`). Keep the run folders side by side: at the end of each run the script looks in the folder that contains the output folder for earlier runs of the same tenant and builds the drift report from them (see [Tenant configuration drift](#tenant-configuration-drift)). The output contains tenant data; store and share the entire folder accordingly.

### Other run options

These commands assume you are already in the script folder. Skip switches reduce coverage; they do not grant access. Run `Get-Help .\Invoke-PPCSReview.ps1 -Full` for every parameter, or see [Parameters](#parameters).

| I want to | Command |
|---|---|
| Take a first look, for one tenant | `.\Invoke-PPCSReview.ps1 -TenantId contoso.onmicrosoft.com -Profile Quick -OpenReport` |
| Let sign-in determine the tenant instead of naming one | `.\Invoke-PPCSReview.ps1 -OpenReport` |
| Write only the Word report, only the deck, or two of the three | `-Format Docx`, `-Format Pptx` or `-Format Html,Docx` |
| Put a customer name and a preparer on the cover | `-CustomerName "Contoso" -PreparedBy "Jane Doe"` |
| Skip the Graph and Dataverse checks when I lack their permissions | `-SkipDataverse -SkipEntra` |
| Skip only the Microsoft 365 Copilot checks | `-SkipM365Copilot` |
| Also read self-service purchase (MSCommerce module) and Copilot in Teams policies (MicrosoftTeams module); each module opens its own sign-in | `-UseAdminModules` |
| Sign in with my own public-client app registration (see [Using your own app registration](#using-your-own-app-registration-optional)) | `-ClientId "00000000-0000-0000-0000-000000000000"` |
| Reuse an `Az.Accounts` session (`Install-Module Az.Accounts`) | `-AuthMethod Az` |
| Sign in as an application with a certificate, with nobody at the keyboard (see [Running in a pipeline](#running-in-a-pipeline) and [Unattended sign-in as an application](docs/service-principal.md)) | `-AuthMethod Certificate -TenantId contoso.onmicrosoft.com -ClientId <application ID> -CertificateThumbprint <thumbprint>` (or `-CertificatePath .\review.pfx`, with its password in `PPCS_CERTIFICATE_PASSWORD`) |
| Sign in as an application with a client secret (the secret only from the environment variable) | `$env:PPCS_CLIENT_SECRET = '<secret value>'`, then `-AuthMethod ClientSecret -TenantId contoso.onmicrosoft.com -ClientId <application ID>` |
| Compare with a previous run | `-BaselinePath .\PPCS-Review-20261101-090000` |
| Look for earlier runs (for the drift report) in another folder and keep the 12 most recent, or leave the drift report out | `-HistoryPath D:\Reviews\Contoso -MaxHistoryRuns 12`, `-SkipDrift` |
| Record accepted risks (see [Accepting a risk](#accepting-a-risk); start from `docs\exceptions-template.csv`) | `-ExceptionsPath .\exceptions.csv` |
| Fail a scheduled run or a pipeline on High or Critical gaps (see [Running in a pipeline](#running-in-a-pipeline)) | `-AuthMethod Certificate -TenantId contoso.onmicrosoft.com -ClientId <application ID> -CertificateThumbprint <thumbprint> -Format Html -FailOn High -Quiet` (or `-AuthMethod Az` with an `Az.Accounts` session that is already signed in) |
| Produce a copy that is safer to share, and keep a private map of the pseudonyms outside the output folder | `-Redact -RedactionMapPath D:\private\contoso-redaction-map.csv` |
| Reuse an output folder that already holds files | `-OutputPath .\out -Force` |
| Save progress after every step on a large tenant, so an interrupted run can continue (see [Continuing an interrupted run](#continuing-an-interrupted-run)) | `-CheckpointPath D:\Reviews\contoso-checkpoint`, then run the same command with `-ResumeFrom D:\Reviews\contoso-checkpoint` |

To use a token (Power Platform API only: Graph, BAP and Dataverse checks are skipped), prompt for it without saving it in shell history:

```powershell
$env:PPCS_ACCESS_TOKEN = [System.Net.NetworkCredential]::new('', (Read-Host 'Power Platform access token' -AsSecureString)).Password
.\Invoke-PPCSReview.ps1 -AuthMethod Token
Remove-Item Env:\PPCS_ACCESS_TOKEN
```

### Running in a pipeline

By default the script ends with exit code 0 whatever it finds, so a scheduled run or a pipeline step cannot tell a clean tenant from one with Critical gaps. `-FailOn` sets the exit code from the findings (every report and data file is still written first):

| Exit code | Meaning |
|---|---|
| `0` | The review finished and, with `-FailOn`, no open gap reached the level. Always the result without `-FailOn`. |
| `1` | The review stopped with an error, for example a sign-in that failed, a mistyped path or a token that has expired. The console says what is wrong (`ERROR`), what to do (`Try`) and where to look (`Details`). The review also stops with 1 when you answer `n` to `Continue anyway?`. |
| `2` | `-FailOn <level>` found at least one open gap at that severity or higher. An open gap is a Fail or Warning that is not an accepted risk; the levels are `Critical`, `High`, `Medium` and `Low`, and `High` also counts Critical. |
| `3` | `-FailOn` found no gap but the tenant could not be rated (fewer than 10 scored checks returned a result), so "no gaps" would mean nothing. Read the `Not verified:` lines of the RESULT block or **Appendix > Getting more coverage** and fix the access first. |

Not verified findings never fail the gate on their own, because they are unknown rather than gaps; the exit code 3 is what stops a run that verified almost nothing from passing. The word on the RESULT line (`OK`, `INCOMPLETE`, `FAILED` or `NOT RELIABLE`) labels the run and never changes the exit code, so a pipeline that must not accept a run with no inventory also reads `Outcome.Class` in `run-summary.json`. A scan limit that cut a step short (`-MaxDataverseEnvironments 10`) is a coverage gap, not a gap in the tenant, so it does not change the exit code either: the gate judges only what was scanned, the console adds `Gate note: 1 scan limit(s) were reached, so the verdict covers only what was scanned`, and `run-summary.json` (`Coverage`) lets a later step check it. A pipeline that must cover every environment leaves the limits at their default of `0` and can fail on `Coverage` records with `Truncated` set to true. The console prints one line, for example `Gate (-FailOn High): FAILED. 3 open gap(s) at High or higher (1 Critical, 2 High). Exit code 2.`, followed by the five most urgent gaps that counted (severity, ID and title; `... and N more` when there are more). Under GitHub Actions (`GITHUB_ACTIONS=true`) the same lines are repeated as `::error title=GOVerview gate::...` annotations, and under Azure DevOps (`TF_BUILD=True`) as `##vso[task.logissue type=error;]...` lines. `run-summary.json` has a `Gate` block (`FailOn`, `Enabled`, `Passed`, `ExitCode`, `OpenGaps`, the count per severity, `Reason` and `Findings`, every gap that counted with its ID, severity, status and title), an `Outcome` block (`Class` and `Reasons`) and `Parameters.FailOn`, so a later step can read the result without parsing the console. Accepted risks (`-ExceptionsPath`) are not counted until their acceptance expires.

```powershell
pwsh -NoProfile -File .\Invoke-PPCSReview.ps1 -AuthMethod Az -TenantId contoso.onmicrosoft.com -Format Html -OutputPath .\out -FailOn High
if ($LASTEXITCODE -eq 2) { 'Open gaps: see .\out\report.html' }
```

**Signing in without a person.** A scheduled run or a pipeline cannot enter a device code, so it signs in as an application: `-AuthMethod Certificate` (with `-CertificateThumbprint` for a certificate in your certificate store, or `-CertificatePath` for a PFX file whose password is in `PPCS_CERTIFICATE_PASSWORD`) or `-AuthMethod ClientSecret` (the secret in `PPCS_CLIENT_SECRET`), always with `-TenantId` and `-ClientId`. The secret and the password are read from the environment only, so they stay out of the shell history and the process listing, and the script never writes them anywhere. An application reads only what it was given (a Power Platform role, Microsoft Graph application permissions, a Dataverse application user), the Cloud Policy settings and limited mode of Microsoft 365 Copilot accept a signed-in user only, and tenant settings, tenant isolation, data policies and Managed Environment settings stay Not verified because the legacy API would need a registration that is not read-only. [Unattended sign-in as an application](docs/service-principal.md) has the setup, what an app-only run can and cannot read, and GitHub Actions and Azure Pipelines examples. The other unattended routes are unchanged: `-AuthMethod Az` with an `Az.Accounts` session that is already signed in (as a user, or as a service principal, in which case it is an app-only run with the same limits) and `-AuthMethod Token` with a token in `PPCS_ACCESS_TOKEN` (which covers only the Power Platform API). Start the script with `-File` (or from a PowerShell prompt) so that the exit code reaches the caller; `-Format Html,Docx` works with `pwsh -File` too. In a pipeline, a log or any run where output is redirected, the script prints plain lines (no color codes) and never asks a question: when the inventory cannot be read it carries on and the result says `NOT RELIABLE`. Add `-Quiet` to print only warnings, errors, the sign-in steps and the RESULT and gate lines, and `-Force` when the output folder is reused (the script refuses a folder that already holds files).

```powershell
$env:PPCS_CLIENT_SECRET = '<the secret value, from your secret store>'
pwsh -NoProfile -File .\Invoke-PPCSReview.ps1 -TenantId contoso.onmicrosoft.com -AuthMethod ClientSecret -ClientId <application ID> -Format Html -OutputPath .\out -FailOn High -Quiet
```

To run the review every month or week and be told when something needs attention, see [Running on a schedule](#running-on-a-schedule).

### Running on a schedule

A governance review is most useful when it repeats, and the drift report needs the earlier runs. [Running the review on a schedule, and getting alerts](docs/scheduling.md) explains how to pick a schedule, keep the run folders side by side so that drift works, store the outputs safely, and be told when something needs attention. Three things in the `companions` folder help. None is part of the review, and none signs in or reads a tenant:

- `companions/Send-PPCSAlert.ps1` reads a finished run folder and decides whether to alert: the outcome is not OK, the `-FailOn` gate failed, a Critical or High finding is new, the maturity score dropped, or the run is too old (the schedule stopped). It always writes `alert.json` and `alert.md` (counts, finding IDs and titles only), exits with `0` (nothing to alert), `10` (alert raised) or `1` (error), and can post a short message to a Microsoft Teams workflow, a Slack incoming webhook or any JSON endpoint. It is a dry run until you pass `-Send`, and the webhook address is read only from the environment variable `PPCS_ALERT_WEBHOOK`.
- `companions/Register-PPCSSchedule.ps1` registers (and removes) a Windows Task Scheduler task that runs the review every month or week, with no secret in the task, and the alert after it. `-WhatIf` shows what it would do.
- `companions/templates/` holds a GitHub Actions workflow and an Azure DevOps pipeline to copy into your own repository. `docs/scheduling.md` has cron and systemd examples for Linux and macOS.

### Continuing an interrupted run

A review of a large tenant can run for hours, and what the steps find is kept in memory until the report is written, so a closed window, a lost connection or Ctrl+C used to mean starting over. (A stopped run still writes what it found so far to a `partial` folder, marked incomplete, but it cannot continue from it.) Two opt-in parameters change that; without them nothing is saved and a run is exactly as it was.

- `-CheckpointPath <folder>` saves the results after the inventory and after every step (the first save is the inventory, then one per step) to a new or empty folder.
- `-ResumeFrom <folder>` continues from that folder: the steps that were done are skipped (`Skipping: <step> (done in the checkpoint)`), their saved results are used, and the other steps run. The run keeps saving to the same folder.

```powershell
.\Invoke-PPCSReview.ps1 -TenantId contoso.onmicrosoft.com -MaxDataverseEnvironments 50 -CheckpointPath D:\Reviews\contoso-checkpoint
# ... the window is closed during the Dataverse steps; run the same command again with -ResumeFrom
.\Invoke-PPCSReview.ps1 -TenantId contoso.onmicrosoft.com -MaxDataverseEnvironments 50 -ResumeFrom D:\Reviews\contoso-checkpoint
```

What to know before you use it:

- **The checkpoint holds tenant data.** It has the real names, accounts and IDs the steps found (the inventory, the findings and their evidence, the API log), even with `-Redact`, so it is not a file to share: keep it private. It never holds a token, a response header or the sign-in. The script refuses a checkpoint folder inside the output folder (the part you share), and it deletes the checkpoint when the reports are written (anything else you put in the folder stays). `.gitignore` excludes `ppcs-checkpoint*/` next to the script.
- **Resume it with the same settings.** A checkpoint is tied to the script version, the tenant (the one you sign in to), the `-Redact` setting and the scope and limit parameters (`-Skip*` switches, `-Max*` limits, `-StaleDays`, the thresholds, the hosts and `-AuthMethod`, and the checklist). `-ResumeFrom` refuses a checkpoint that does not match, with the reason, before it reads the tenant. The output folder, `-Format`, `-FailOn`, `-CustomerName`, `-OpenReport` and the other output parameters can differ.
- **The skipped steps are as old as the checkpoint.** Their results come from the time of the checkpoint, so they can differ from the tenant now. The report says so (Limitations > Resumed run), and the console says when the checkpoint was saved. Sign in again as before: the run asks for a sign-in, and it must be the same tenant.
- **A step that stopped with an error counts as done**, as in a run that was not interrupted (it is a Not verified finding). A step that was running when the run stopped starts again from its beginning.
- **It never stops the run.** If the folder cannot be written (a full disk) or a result cannot be saved, the run warns once and goes on without saving more.
- **How much it saves.** Each step adds a small file with its new findings and the latest state; the inventory is written once. A checkpoint is as big as the results: on a made-up large tenant (20,000 apps in the inventory and 100 findings with 250 evidence rows each) it was 11 MB, the inventory was saved once (about 20 s), each step's save took 2 to 4 s and a resume read it in about 14 s, small against a run of hours. The checkpoint file is read as untrusted input (size, depth and value limits, no code is run, only the types the script writes), so a damaged or edited checkpoint is refused with a message.

## What you get, in detail

The table under [What you get](#what-you-get) lists the files. This is what each part of the output is for.

- **Three report documents from the same results.** `report.html` is the interactive report, `report.docx` is a Word report for reading, editing and attaching to a customer document, and `report.pptx` is a PowerPoint deck with speaker notes for a readout. The numbers always match. All three are written by default; `-Format` chooses which. See [Choosing the report formats](#choosing-the-report-formats).
- **The answer first.** The **Summary** opens with one sentence on how the tenant is doing (for example `Critical risk: 8 urgent fixes cannot wait, 3 of them are quick wins.`) beside the maturity band and its change since the last run, then three columns (how are we doing, what do I do first, who does it), a door for each role, the dates that matter, the decisions that are yours and the key numbers, each saying what it is out of. See [The Summary](#the-summary). `executive-overview.html` is a short document for leaders that prints on one or two pages: the same verdict, five key numbers, the urgent and high-risk fixes, who has to act, the first dates and the decisions that are still open. See [Executive overview](#executive-overview).
- **Pages by question,** in five groups: **Brief** (Summary, Since last run), **Plan** (Start here, Roadmap, Accepted risks), **Explore** (Scorecard, Estate, Environments, Agents, Data policies, People and access, Spend and capacity, Usage), **Evidence** (All findings, Manual checks) and **Method** (Appendix). Estate, People and access and Spend and capacity are new in 2.3.0, and the Agents and Environments pages say more. See [Reading the report](#reading-the-report) and the [reading guide by role](docs/reading-guide.md).
- **Made to be read, printed and handed over.** Print one page or the whole report in black on white, find text on every page with Ctrl+F (Edge and Chrome), and copy any finding as a link or as a plain-text ticket. The report works with a keyboard and a screen reader, in forced-colors and high-contrast modes, and on a narrow screen. See [Reading the report](#reading-the-report).
- **<!--n:checks-->181<!--/n--> automated checks in <!--n:areas-->18<!--/n--> areas.** Each finding has a status, a severity, a confidence, an evidence table, the recommended action, why it matters, a suggested owner role and effort level, and two or three Microsoft Learn references. See [What it checks](#what-it-checks).
- **Nothing is silently skipped or guessed.** The checks map to the numbered items in the assessment framework (`PowerPlatform_CopilotStudio_Security_Review_v2.docx`): 102 of its <!--n:items-->167<!--/n--> items have at least one automated finding, fully or in part (104 with `-UseAdminModules`, which adds 2.7 and 15.7); the rest appear as manual checks. What the signed-in user or the application cannot read is **Not verified**, grouped by cause under **Appendix > Getting more coverage**, and a scan limit that cut a step short is shown on the console, on every affected finding and in the reports. Each run's `checklist-coverage.csv` and Manual checks section show exactly what that run covered.
- **Hand-off to the people who fix it:** `owner-outreach.csv` (who to notify, with their at-risk assets and the recommended action) and `workitems-azure-devops.csv` and `workitems-jira.csv` (the open gaps as work items you can import into a tracker). See [Owner routing and hand-off](#owner-routing-and-hand-off).
- **Change over time:** **Since last run** (`-BaselinePath`), the **tenant configuration drift** report (earlier runs next to the output folder, no baseline parameter needed) and **accepted risks** (`-ExceptionsPath`): gaps the customer accepted on purpose, with a reason, owner and expiry date, left out of the score but visible until they expire.
- **Share safely:** `-Redact` writes the same report and exports with names, accounts, IDs and URLs replaced by consistent pseudonyms. See [Sharing a report safely](#sharing-a-report-safely).
- **For scheduled runs and pipelines:** `-FailOn` sets the exit code (2 when an open gap reaches the severity you name, 3 when the tenant could not be rated, 0 otherwise) and `-Quiet` shortens the log. See [Running in a pipeline](#running-in-a-pipeline).

## What the report looks like

The screenshots come from the [sample report](docs/sample-report/README.md), made from a made-up tenant ("Contoso Energy") by `tools\New-SampleReport.ps1`, so they show the real pages with invented data. You can click through that report yourself: the [interactive sample report](https://russrimm.github.io/PowerPlatformGOVerview/sample-report/report.html) is published with GitHub Pages and is one self-contained file that works offline (on github.com the same file shows as source, so download `docs/sample-report/report.html` if you prefer a local copy). The first screenshot is at the top of this page. **The [screenshot walkthrough](https://russrimm.github.io/PowerPlatformGOVerview/) shows the whole output, page by page, with a note on what to look at first.** Its source is [docs/index.html](docs/index.html) and the pictures are in `docs/assets/screens` (see [Repository contents](#repository-contents)).

<details>
<summary>The console, and a screenshot of every page</summary>

**The console:** the banner, the sign-in, one line per step, the RESULT block and the FILES block. These are the real lines of a run against a mocked network (the sample has no tenant to sign in to), with the sign-in address and the one-time code left out of the pictures.

![The start of a run in a dark terminal: the banner, a Sign in section that ends with the account and tenant that signed in, and the number of environments, agents, apps and flows found](docs/assets/screens/console-1-start.png)

![The checks in a dark terminal: one line per step with its findings, Not verified count and time, the Not verified steps in yellow and the failed calls under them](docs/assets/screens/console-2-steps.png)

![The end of a run in a dark terminal: the INCOMPLETE result with the most urgent gaps and what could not be verified, grouped by cause](docs/assets/screens/console-3-result.png)

**Start here:** 16 rows (the framework's 14 highest-value checks and two usage-first rows), each with its result, what was found and the checklist items behind it.

![Start here: a table of the highest-value checks with their result (Fail, Warning), what was found and the checklist items behind each](docs/sample-report/report-start-here.png)

**30/60/90-day roadmap:** open items grouped into Contain, Standardize, Automate and measure, and Optimize.

![The 30/60/90-day roadmap in four columns, Contain (17), Standardize (36), Automate and measure (12) and Optimize (0), each item with its status, suggested owner and effort](docs/sample-report/report-roadmap.png)

**Scorecard:** the 18 governance areas as one ranked list, lowest score first, each with its score and maturity band, the biggest open gap and a suggested owner.

![The Scorecard as a ranked list with a Sort by control: Copilot Studio configuration and publishing at 30 percent (At risk) first, then Environments and Managed Environments and Capacity and cost, each with its biggest gap and suggested owner](docs/sample-report/report-scorecard.png)

**Estate:** the makers, the assets they own and the connectors in use.

![Estate: 15 environments, 50 makers, 645 assets and 26 connectors in use, and the start of the table of makers](docs/sample-report/report-estate.png)

**Environment profile:** every environment with its management, security group, rating and risk flags, what it holds and audits, and who made it and how it is kept.

![Environment profile: the risk register with each environment's type, whether it is managed, admins, rating, risk score, flags and links to its data policies and findings](docs/sample-report/report-environments.png)

**Agent risk register:** every Copilot Studio agent scored from its authentication, channels, sharing, credentials and knowledge signals, and how each agent is built and shared.

![Agent risk register: counts by rating (1 Critical, 4 High) and the first agents with their authentication, channels, risk score and signals](docs/sample-report/report-agents.png)

**Data policies:** every data policy and advanced connector policy, where it applies and how it treats each connector.

![Data policies: the summary of 2 data policies, 2 advanced connector policies and 15 environments, 13 covered by a policy and 2 with none, and call-outs that explain what applies where](docs/sample-report/report-policies.png)

**People and access:** who can administer or change production, directly, through a team, as an eligible role or as an application.

![People and access: a notice that application users could not be read in 9 of 13 environments, 32 people with privileged access, 2 guests, application users as a floor (1+) and environments with more than 5 System Administrators](docs/sample-report/report-people.png)

**Spend and capacity:** capacity by type, where Copilot Credits go and which licenses are idle.

![Spend and capacity: Dataverse database use at 124.4 percent of its entitlement (Needs action), 3 environments in credit overage, 28,507 credits consumed, 420 of 500 Copilot seats assigned and the billing policies](docs/sample-report/report-spend.png)

**Usage and adoption:** the busiest and unused apps, flows and agents, so the strongest controls go where they matter most.

![Usage and adoption: a table of the most-used assets that also have open recommendations, with users in the last 30 days](docs/sample-report/report-usage.png)

**All findings:** filterable by status, severity, owner and area, with evidence behind every result.

![All findings: filter buttons for status, severity and owner, an area filter and a search box, and the first areas with their counts and maturity](docs/sample-report/report-findings.png)

**A single finding:** what we found, the recommended action, why it matters, and Microsoft Learn references.

![Finding 9.1, Agents configured with No authentication, opened: what was found, the recommended action and why, the evidence table of four agents, Microsoft Learn links, and the Copy link and Copy as ticket buttons](docs/sample-report/report-finding-detail.png)

**Executive overview:** for leaders, one or two printed pages: the verdict, the urgent and high-risk fixes, who has to act, the first dates and the decisions that are still open.

![The executive overview: the map of the three documents, the verdict band (Critical risk, maturity 62 percent) and the first key numbers: 15 urgent fixes, 28 high-risk fixes, 60 recommended fixes and 18 quick wins](docs/sample-report/report-executive.png)

**Tenant configuration drift:** a verdict on what changed since the earlier runs, then the controls, settings, environments and agents behind it.

![Tenant configuration drift: the verdict "Mixed: 1 control got worse and 5 improved or were resolved since 2026-11-14", the maturity band and the first drift numbers](docs/sample-report/report-drift.png)

</details>

## What's new

Version 2.3.0 (see [CHANGELOG.md](CHANGELOG.md)):

- **A report built around questions.** Five groups of pages (Brief, Plan, Explore, Evidence, Method), one design system that always shows a status as a glyph and a word, and an answer-first Summary: the verdict in one sentence, the maturity band and its change since the last run, what to fix and who does it, a door for each role ("Start with your question"), the dates that matter (each with its Microsoft Learn page and the day it was checked), the decisions that are yours and key numbers that say what each is out of. A note for a run that is not OK (INCOMPLETE, NOT RELIABLE or FAILED) replaces the old Provisional wording, and the Appendix gains **Terms and numbers**. See [The Summary](#the-summary).
- **Three new pages, richer Agents and Environments pages, and eleven new data files.** **Estate** (what you have, who builds it and what it connects to: `makers.csv`, `asset-register.csv`, `connector-usage.csv`), **People and access** (who can administer or change production: `privileged-access.csv`) and **Spend and capacity** (capacity, Copilot Credits, seats and billing policies, in credits and capacity units and never prices: `capacity.csv`, `credit-consumption.csv`, `environment-entitlements.csv`, `licenses.csv`, `billing-policies.csv`), plus `important-dates.csv` and `decisions.csv` from the Summary. The Agents page adds how each agent is built and shared, and the Environments page adds who made each environment and how it is kept; `agent-risk-register.csv` and `environment-profile.csv` gain columns at the end. The new pages are informational: no finding, score or exit code changes, and none makes a call the checks did not already make, apart from two optional reads on the Spend page. See [What the new pages answer](#what-the-new-pages-answer).
- **Cost, seat and access context.** Three checks read what the Spend and People pages used to list as not read. **Seat activity** (18.9) reads the Microsoft 365 Copilot usage report and says how many assigned Microsoft 365 Copilot seats had no activity in the last 28 days (`-SeatActivityDays` picks 7, 28, 90 or 180): Info with a recommended action, never a security gap, and counts only when your tenant conceals user names in reports. It needs the delegated Microsoft Graph permission `Reports.Read.All`, and `-SkipSeatActivity` leaves it out. **Credits by funding class** (15.2) splits last month's Copilot Credits into prepaid, pay-as-you-go, overage and non-billable. **Power Platform role-based access control** (2.1, preview) lists who holds Owner, Contributor or RBAC Administrator for the whole tenant, rates more than 5 principals a Warning and a group Info with a recommended action, and puts the holders on the People and access page. `licenses.csv`, `credit-consumption.csv` and `privileged-access.csv` gain columns or rows at the end. Some things stay unread, each with its reason: how much of each spending policy's limit was used, prices, who an individual app, flow or agent is shared with, and custom Dataverse roles. See [What it does not check](#what-it-does-not-check).
- **A console that reads like one voice.** A banner, a three-step sign-in block, one `[n/N]` line per step, a RESULT block (OK, INCOMPLETE, FAILED or NOT RELIABLE, the three most urgent gaps, what could not be verified and what to do) and a FILES block, in one vocabulary, with plain lines in a log or a pipeline. See the example in the [Quick start](#4-run-the-review-and-sign-in).
- **A guided start that fails fast.** `-Profile Quick|Standard|Deep` (Quick is a first look), `-Quiet` and `-Force`; parameters must be named. A mistake in an input or a failed sign-in prints `ERROR`, `Try` and `Details` instead of a stack, with the cause and the action. An empty or refused inventory prints the role, PIM and wrong-tenant advice and the result says NOT RELIABLE, a run in which most calls failed says FAILED, and Ctrl+C keeps what was found under `partial\`.
- **A report you can print, search and hand over.** **Print this page** and **Print everything** (black on white, each topic on its own sheet), Ctrl+F finds text on every page in Edge and Chrome, and every finding copies as a link or as a plain-text ticket. The report is usable with a keyboard and a screen reader and in forced-colors and high-contrast modes, and no page scrolls sideways at 320 px. The Scorecard is one ranked list with the biggest gap and an owner for each area, and the executive overview and the drift report open with a verdict, a map of the three documents and a print layout of their own. See [Reading the report](#reading-the-report).
- **Safer defaults.** Every environment is scanned (the four environment limits default to `0`, no limit, where they used to be 10, 200, 100 and 25), and the Power Apps admin module only signs in behind `-UseAdminModules`, so an unattended run never waits for a window nobody can see.
- **Better for pipelines.** The `-FailOn` gate prints the five most urgent gaps and writes `::error` (GitHub Actions) or `##vso[task.logissue]` (Azure DevOps) lines, and `run-summary.json` carries the gate and the run outcome.
- **Unattended sign-in as an application.** `-AuthMethod ClientSecret` and `-AuthMethod Certificate` (with `-CertificateThumbprint` or `-CertificatePath`, plus `-TenantId` and `-ClientId`) sign in with no person at the keyboard, so a schedule or a pipeline can run the review. The secret and the PFX password come from `PPCS_CLIENT_SECRET` and `PPCS_CERTIFICATE_PASSWORD` only and are never written anywhere; the script asks for a new token for each service before the old one expires; and an application reads only what it was given (a Power Platform role, Microsoft Graph application permissions, a Dataverse application user), so the rest is Not verified with the cause and the fix. The report, `run-summary.json` and the Appendix name the application, and its Limitations list what an app-only run is expected to miss. [Unattended sign-in as an application](docs/service-principal.md) has the verified setup, the Graph application permission for each check, what an app-only run can and cannot read, and examples for GitHub Actions and Azure Pipelines. It was tested against a mocked token endpoint and a mocked tenant only.
- **Continue an interrupted run.** `-CheckpointPath <folder>` saves the results after the inventory and after every step, and `-ResumeFrom <folder>` skips the finished steps and carries on, with the same findings and fewer calls. It is opt-in, and the checkpoint holds tenant data, so keep it private. See [Continuing an interrupted run](#continuing-an-interrupted-run).
- **PowerShell 7 or later is required (breaking).** Windows PowerShell 5.1 is no longer supported: the script stops at once with exit code 1 and a message that gives the install command. Install PowerShell 7 next to it (nothing is replaced), start the script with `pwsh`, and change any scheduled task or pipeline step that starts `powershell.exe`. Nothing else changes. See [Installing PowerShell 7](#installing-powershell-7).
- **Documentation you can enter.** A front door and a quick start in this README, a [screenshot walkthrough](https://russrimm.github.io/PowerPlatformGOVerview/) and an [interactive sample report](https://russrimm.github.io/PowerPlatformGOVerview/sample-report/report.html) on GitHub Pages, the check reference moved to [docs/checks.md](docs/checks.md), and new pages: [troubleshooting](docs/troubleshooting.md), [after the run](docs/after-the-run.md), a [reading guide by role](docs/reading-guide.md), a [glossary](docs/glossary.md) and a [sample report](docs/sample-report/README.md) from a made-up tenant.

<details>
<summary>Version 2.2.0</summary>

- **A Data policies page** (and a matching section in the Word report, three slides in the deck and six CSV files): every data policy and advanced connector policy, where each is assigned, what each sets, the policies that apply to every environment, and how each policy classifies each connector, all searchable and filterable in `report.html`. It reads one extra optional endpoint on the Power Platform API host the review already uses, so it needs no new permission, and it adds no finding and changes no score. See [The Data policies page](#the-data-policies-page).
- **Failed calls explain themselves, and 18.6 no longer ends in an unexplained HTTP 403.** A Not verified finding and `api-log.csv` now show the service's own error (`HTTP 403 Forbidden - InsufficientDelegatedPermissions: ... missing required delegated permissions: <name>`), with a Recommendation that names the permission and the steps. When the older credit consumption call is refused, 18.6 and 18.7 are read from the documented Copilot Credit usage report (`-SkipCreditReport` turns that off). See [Permissions and consent](#permissions-and-consent) and [My app registration still gets 403](#my-app-registration-still-gets-403).
- **A Word report and a PowerPoint deck** (`report.docx`, `report.pptx`) next to the HTML report, and a `-Format` switch (`All`, `Html`, `Docx`, `Pptx`) that picks which to write. Both are built from the same results as `report.html`, by the script, with no Office, module or download, and `-Redact` applies to them. See [Choosing the report formats](#choosing-the-report-formats) and [The Word report and the PowerPoint deck](#the-word-report-and-the-powerpoint-deck).
- **Executive overview** (`executive-overview.html`): a short page with the overall risk level and how many of the recommended fixes are urgent or high risk, who has to act and how much work it is. See [Executive overview](#executive-overview).
- **Tenant configuration drift report** (`drift-report.html`, `drift-history.csv`, `drift-changes.csv`): at the end of each run the script finds earlier runs of the same tenant next to the output folder and combines their statistics with the latest ones. `-HistoryPath`, `-MaxHistoryRuns` and `-SkipDrift` control it, and `-OpenReport` now opens these pages too. See [Tenant configuration drift](#tenant-configuration-drift).
- **Microsoft 365 Copilot and Cowork checks** (`-SkipM365Copilot` turns them off): the Copilot Cloud Policy settings (web search, image generation, the open file, Copilot Chat pinning, Admin Copilot), limited mode in Teams meetings and enhanced personalization (memory), the Copilot Credits spending policies that grant access to Copilot Cowork (who can use it, limits, alerts and the credit balance), the Microsoft 365 agent catalog and its pending requests, and the Copilot licenses (9.6, 2.3, 15.2, 1.7 and 18.9). They need Copilot-specific Microsoft Graph permissions that the default sign-in client may not have, so each data source is Not verified when it cannot be read. See [Access required](#access-required) and the entries under [Capacity and cost](docs/checks.md#15-capacity-and-cost).
- **Opt-in admin modules** (`-UseAdminModules`): self-service purchase through the MSCommerce module (15.7, also 2.7), the Copilot policies for Teams meetings and calls through the MicrosoftTeams module (2.3) and, only when the data policy endpoints do not answer, the data policies through the Power Apps admin module (4.1). Each module signs in on its own. The script uses a module that is already installed; it never installs one or changes a setting.
- **A new suggested owner role,** Microsoft 365 / AI admin, for the Copilot settings, spending policies, agent catalog, licenses and self-service purchase.
- **Dataverse team counts and membership** (6.2): teams per environment by type (owner, Microsoft Entra security group, Microsoft 365 group, access and default teams), member counts for every team, and the teams that hold administrator or build roles, including a default team or a team with guest members that holds one. `-MaxTeamsPerEnvironment` caps the team list. See [What it checks](docs/checks.md#6-dataverse-and-data-protection).
- **Administrator, maker and transcript viewer counts now include teams.** The System Administrator count (6.1) and the production maker list (3.3) count people who hold the role through a team, so they can rate higher than before, and the transcript viewer list (6.5) shows how many members each team has.
- **More Dataverse governance checks:** business unit structure (6.2), column security (6.3), audit retention and access logging (6.4), transcript deletion jobs (6.5), who holds the agent author roles (9.8), application users and the roles they hold (5.4), service endpoints and webhooks (8.6), environment variables that may hold secrets (5.10), and solutions that use the default publisher (13.1).
- **Ten more governance checks,** chosen from a gap analysis of the existing coverage against Microsoft Learn guidance: environments that no data policy covers (4.4), Conditional Access blocking of legacy authentication (5.1), the Storage SAS IP rule and SAS call logging (6.6), flow run resubmission by other users (8.4), secret-reading flow actions without secure outputs (8.5), flows and agents that call `http://` addresses (8.6, 11.7), add-on capacity allocation (15.1) and assets in trial environments (3.9). None needs a new permission or an extra sign-in. See [All checks at a glance](#all-checks-at-a-glance).
- **Accepted risks** (`-ExceptionsPath`): record a gap the customer has accepted, with a reason, owner and expiry date. It leaves the score but stays visible until it expires. See [Accepting a risk](#accepting-a-risk).
- **Owner routing and hand-off:** a suggested fixer role and effort on every finding, `owner-outreach.csv` (who to notify, with their at-risk assets), and Azure DevOps and Jira work item files.
- **Share-safe reports** (`-Redact`): names, accounts, IDs and URLs replaced with consistent pseudonyms. See [Sharing a report safely](#sharing-a-report-safely).
- **A suggested next step in the About text:** contact your Microsoft Customer Success Account Manager (CSAM) to schedule a review of the findings with a Microsoft Cloud Solution Architect (CSA).

</details>

<details>
<summary>Version 2.1.0</summary>

- **Managed Environments coverage is informational and recommended**, not a Fail or Critical gap. How far to roll it out is each customer's decision.
- **A "Why" line under every "Do"** in "Fix these first" and in each finding card.
- **Dataverse environment security checks:** IP firewall, IP address-based cookie binding, content security policy, session and inactivity timeouts (all informational and recommended), and guest access to Dataverse.
- **Copilot Studio agent access checks:** agents reachable from other Microsoft Entra tenants (multitenant mode), agents that do not ask for sign-in up front, and who holds the Bot Transcript Viewer role.
- **Managed Environment settings:** sharing limits on the default environment for canvas apps and agents, solution checker enforcement, and maker welcome content.
- **Microsoft Learn links on every finding**, an About dialog, a Microsoft blue theme, and a complete reference of every check (now in [docs/checks.md](docs/checks.md)).

</details>

## Parameters

The parameters most runs use are in the first table. The rest are grouped by purpose below it. Every parameter has an entry in `Get-Help .\Invoke-PPCSReview.ps1 -Full`.

### Common

| Parameter | What it does | Described under |
|---|---|---|
| `-TenantId` | The tenant to review: a domain such as `contoso.onmicrosoft.com` or a tenant ID (a GUID). | [Sign-in](#sign-in) |
| `-Profile` | How much to read: `Quick` (a first look), `Standard` (the default) or `Deep`. | [Scope and limits](#scope-and-limits) |
| `-OutputPath` | The folder for the report and exports (a new folder; `-Force` reuses one that already holds files). | [Output](#output) |
| `-Format` | The documents to write: `All`, `Html`, `Docx` or `Pptx`, one or several. | [Output](#output) |
| `-OpenReport` | Open `report.html` when the run finishes. | [Output](#output) |
| `-Redact` | A copy of the results with names, accounts, IDs and URLs replaced by pseudonyms. | [Share safely](#share-safely) |
| `-FailOn` | The exit code for a scheduled run or a pipeline: `None`, `Critical`, `High`, `Medium` or `Low`. | [Pipelines](#pipelines) |

### Sign-in

How the script signs in. The default device code sign-in needs no module; you sign in as an administrator of the tenant you want to review. `-AuthMethod ClientSecret` and `-AuthMethod Certificate` sign in as an application, with nobody at the keyboard; their credential comes from the environment and never from a parameter (`PPCS_CLIENT_SECRET`, `PPCS_CERTIFICATE_PASSWORD`). See [Unattended sign-in as an application](docs/service-principal.md).

| Parameter | Default | Purpose |
|---|---|---|
| `-TenantId` | `organizations` | Tenant domain or ID to sign in to: a domain such as `contoso.onmicrosoft.com` or a tenant ID (a GUID), not an e-mail address or a URL. **Required** with `-AuthMethod ClientSecret` and `Certificate`, where `organizations`, `common` and `consumers` are refused. |
| `-AuthMethod` | `DeviceCode` | `DeviceCode` uses the OAuth device code flow. `Az` uses or starts an `Az.Accounts` session (a session signed in as a service principal gives an app-only run). `Token` uses `-AccessToken` for the Power Platform API only, so Graph (including the Microsoft 365 Copilot checks), BAP and Dataverse checks are skipped. `ClientSecret` signs in as an application with the secret in `PPCS_CLIENT_SECRET`. `Certificate` signs in as an application with a certificate (`-CertificateThumbprint` or `-CertificatePath`). `ClientSecret` and `Certificate` request a new token for each service before the old one expires, and read only what the application was given. |
| `-ClientId` | `1950a258-227b-4e31-a9cf-717495945fc2` | The application (client) ID. For device code sign-in it is optional: the ID of a public client, a GUID; supply your own app registration only when the default client lacks consent for something you want read, for example the Microsoft 365 Copilot permissions (see [Using your own app registration](#using-your-own-app-registration-optional)). `-AuthMethod Az` and `-AuthMethod Token` do not use it. **Required** with `-AuthMethod ClientSecret` and `Certificate`: the ID of your own app registration, because the default client is a public client that cannot sign in with a secret or a certificate. |
| `-CertificateThumbprint` | none | With `-AuthMethod Certificate`: the thumbprint (40 hexadecimal characters) of a certificate with a private key in `Cert:\CurrentUser\My` or, if it is not there, `Cert:\LocalMachine\My`. Give this or `-CertificatePath`, not both. The certificate must have an RSA private key and be inside its validity period; the script warns when it expires within 30 days. |
| `-CertificatePath` | none | With `-AuthMethod Certificate`: the path of a PFX file that holds the private key. Its password, if it has one, is read from the environment variable `PPCS_CERTIFICATE_PASSWORD` and never from a parameter. Give this or `-CertificateThumbprint`, not both. |
| `-AccessToken` | none | Bearer token for `https://api.powerplatform.com` with `-AuthMethod Token`. If omitted, the `PPCS_ACCESS_TOKEN` environment variable is used. The token is checked before any call: one that is not a token, has expired or is for another service is refused with a message that says which. |

### Scope and limits

What to read and how much. A skip switch reduces coverage; it does not grant access. A limit that cuts a step short is shown everywhere (see [Scan limits and large tenants](#scan-limits-and-large-tenants)). `0` means no limit for the four environment limits.

| Parameter | Default | Purpose |
|---|---|---|
| `-Profile` | `Standard` | How much to read: `Quick`, `Standard` or `Deep`. `Quick` is a first look: it skips the per-environment Dataverse reads (about 31 of the roughly 34 calls a full run makes for each environment), the deep agent and flow scans, the usage analysis and the hand-off files, and writes the HTML report only (`-SkipDataverse -SkipDeepScan -SkipUsage -SkipHandoff -Format Html`). `Standard` is the default behavior. `Deep` is Standard plus `-UseAdminModules` (not with `-AuthMethod ClientSecret` or `Certificate`) and `-EvidenceRowLimit 2000`. A parameter you give yourself always wins over the profile (`-Profile Quick -Format Html,Docx` writes both). The profile is shown in the console, under Run parameters and in `run-summary.json` (`Parameters.Profile`). |
| `-SkipLegacyApis` | off | Skip everything read from `api.bap.microsoft.com`: tenant settings, tenant isolation, data policies, Managed Environment settings and the Dataverse URL fallback. |
| `-SkipEntra` | off | Skip Microsoft Graph checks: admin roles, PIM, Conditional Access, owner lookup and the Microsoft 365 Copilot checks. |
| `-SkipM365Copilot` | off | Skip only the Microsoft 365 Copilot checks: Copilot admin settings, Copilot Credits spending policies and Cowork access, last month's credits by funding class, the agent catalog, the Copilot licenses and the seat activity. Use it when your sign-in lacks the Copilot permissions. |
| `-SkipSeatActivity` | off | Do not read the Microsoft 365 Copilot usage report (Microsoft Graph, `Reports.Read.All` as a delegated or an application permission; a person also needs an Entra role that can read usage reports), which says whether the assigned Microsoft 365 Copilot seats are used. Finding 18.9 then counts the seats without saying which are idle, and the Spend and capacity page says Not read for the idle seats. `-SkipM365Copilot` and `-SkipEntra` skip it too. |
| `-SeatActivityDays` | `28` | The period of the seat activity: `7`, `28`, `90` or `180` days (the periods of the usage report). A person is active when the last Microsoft 365 Copilot activity is fewer than that many days before the report date. |
| `-UseAdminModules` | off | Also read self-service purchase through the `MSCommerce` module (15.7, 2.7), the Copilot policies in Teams meetings and calls through the `MicrosoftTeams` module (2.3) and, only when the data policy endpoints do not answer, the data policies through the `Microsoft.PowerApps.Administration.PowerShell` module (`Get-DlpPolicy`, 4.1). The modules must already be installed. Each one signs in on its own, the script never installs a module, changes a setting or signs a module out, and the report lists the switch under Run parameters as Admin modules (opt-in). Without the switch no module sign-in window ever opens. The script refuses the switch with `-AuthMethod ClientSecret` or `Certificate`, because a module signs in as a person. See [Access required](#access-required). |
| `-SkipDataverse` | off | Skip every per-environment Dataverse check. |
| `-SkipDeepScan` | off | Skip the agent topic, knowledge and trigger scan and the flow definition scan (the heaviest Dataverse reads). The agent access settings check still runs. |
| `-SkipUsage` | off | Skip the usage and adoption analysis. |
| `-SkipCreditReport` | off | Do not request the Copilot Credit usage report. The usage analysis reads credit consumption by agent (18.6, 18.7) from the entitlement insight call and, when the service refuses that call (HTTP 401, 403 or 404), requests the documented usage report instead (public preview; the service builds it in the background, often in about five minutes). With this switch 18.6 and 18.7 are Not verified when the older call is refused. See [Permissions and consent](#permissions-and-consent). |
| `-SkipHandoff` | off | Skip `owner-outreach.csv`, `workitems-azure-devops.csv` and `workitems-jira.csv`. The suggested owner and effort columns in the report and in `findings.csv`, `findings.json` and `findings-register.csv` are still written. |
| `-MaxDataverseEnvironments` | `0` (all) | Environments scanned in Dataverse, default then production then sandbox first. `0` scans every environment that has a Dataverse URL; a number limits the scan. A limit that bites labels the findings Sample and is reported at the start and the end of the Dataverse checks, on every affected finding, under Appendix > Getting more coverage and in `run-summary.json`. See [Scan limits and large tenants](#scan-limits-and-large-tenants). |
| `-MaxEnvironmentSettingsCalls` | `0` (all) | Environments whose management settings and Managed Environment settings are read, default then production then sandbox first. `0` reads every environment. |
| `-MaxEntitlementEnvironments` | `0` (all) | Environments whose Copilot credit entitlements are read, default then production then sandbox first. `0` reads every environment. |
| `-MaxAppSharingEnvironments` | `0` (all) | Environments (those with the most apps first) whose app sharing counts are read. `0` reads every environment that has apps. |
| `-MaxAgentComponentsPerEnvironment` | `2000` | Agent components (topics, knowledge, triggers) read per environment. |
| `-MaxFlowDefinitionsPerEnvironment` | `300` | Cloud flow definitions read per environment. |
| `-MaxTeamsPerEnvironment` | `500` | Owner and Microsoft Entra group teams listed per environment for the team counts. Teams that hold an administrator, maker or transcript role are always read in full, and access teams are only counted. A capped list is labeled Sample and its counts are lower bounds. |
| `-FlowRunSampleLimit` | `100` | Cloud flows sampled for run history. `0` skips run history. |
| `-UsageLookbackDays` | `30` | Look-back for credit consumption and flow runs. |

### Output

Where the files go, which documents to write and what they say.

| Parameter | Default | Purpose |
|---|---|---|
| `-OutputPath` | `.\PPCS-Review-<timestamp>` | Folder for the report and exports. Its parent folder must exist. A folder that already holds files is refused (`The output folder already contains N files. Use a new folder, or -Force to reuse it (files from an earlier run may remain).`) before the script signs in. |
| `-Force` | off | Reuse an `-OutputPath` folder that already holds files. They stay, and results of an earlier run can be mixed with this run's, so use a new folder when you can. The script says so in a warning. |
| `-Format` | `All` | The report documents to write: `All`, `Html`, `Docx` or `Pptx`, one value or several (`-Format Html,Docx`, which also works when the script is started with `pwsh -File` or `powershell -File`). `All` writes `report.html` (with `executive-overview.html`, and `drift-report.html` when earlier runs are found), `report.docx` and `report.pptx`. The CSV and JSON files are written whatever you choose. See [Choosing the report formats](#choosing-the-report-formats). |
| `-OpenReport` | off | Open `report.html` when the run finishes (the other pages are listed under FILES in the console). When `-Format` leaves HTML out, the first document that was written opens instead (Word, then PowerPoint). A report that cannot be opened (no browser, no desktop) is a warning and never changes the exit code. |
| `-CustomerName`, `-PreparedBy` | none, signed-in user (`application <client ID>` for an application) | Shown on the report cover and in `run-summary.json`. |
| `-TopN` | `15` | Rows in each top-N list. |
| `-EvidenceRowLimit` | `500` | Evidence rows written per finding CSV. The report shows the first 50. |

### Compare and history

Change over time, and the gaps the customer accepted on purpose.

| Parameter | Default | Purpose |
|---|---|---|
| `-BaselinePath` | none | A previous run folder or its `findings.json`, for the "Since the last run" section. Checked at the start: a path that does not exist is refused. |
| `-HistoryPath` | the folder that contains the output folder | The folder that holds earlier review runs (checked at the start: it must exist). At the end of the run the script looks in it for earlier runs of the same tenant and, when it finds one or more, writes the tenant configuration drift report. Runs made with `-Redact`, runs of another tenant and folders without a `findings.json` are not used. See [Tenant configuration drift](#tenant-configuration-drift). |
| `-MaxHistoryRuns` | `24` | The most recent earlier runs to include in the drift report. |
| `-SkipDrift` | off | Do not look for earlier runs and do not write `drift-report.html`, `drift-history.csv` or `drift-changes.csv`. The executive overview is still written. |
| `-ExceptionsPath` | none | A CSV or JSON file of accepted risks. Matching Fail and Warning findings become Accepted: left out of the score, Fix these first and the roadmap, and listed under Accepted risks. See [Accepting a risk](#accepting-a-risk). |

### Share safely

A copy of the results that is safer to share.

| Parameter | Default | Purpose |
|---|---|---|
| `-Redact` | off | Share-safe mode. Replaces names, accounts, IDs and URLs from the tenant with consistent pseudonyms in every file the run writes, then scans the output folder for anything that survived. Scores, counts and rankings do not change. See [Sharing a report safely](#sharing-a-report-safely). |
| `-RedactionMapPath` | none | With `-Redact`, writes a CSV that maps each pseudonym back to the real value so you can un-redact later. The file holds the real names, so the script refuses a path inside the output folder. No map is written unless you supply this. |

### Pipelines

Scheduled runs and pipelines (see [Running in a pipeline](#running-in-a-pipeline)). `-Force` is under [Output](#output).

| Parameter | Default | Purpose |
|---|---|---|
| `-FailOn` | `None` | Sets the exit code for scheduled runs and pipelines: `None`, `Critical`, `High`, `Medium` or `Low`. With a level, the script exits with 2 when an open gap (a Fail or Warning that is not an accepted risk) has that severity or higher, and with 3 when there is none but the tenant could not be rated; otherwise 0. Without it the exit code does not depend on the findings. See [Running in a pipeline](#running-in-a-pipeline). |
| `-Quiet` | off | Print only warnings, errors, the sign-in steps and the RESULT and gate lines, for a log or a scheduled run. |
| `-CheckpointPath` | none | Opt-in. A new or empty folder, outside the output folder, where the run saves its results after the inventory and after every step so an interrupted run can continue with `-ResumeFrom`. The folder holds the real names from the tenant even with `-Redact` (never a token), and it is deleted when the reports are written. See [Continuing an interrupted run](#continuing-an-interrupted-run). |
| `-ResumeFrom` | none | Opt-in. The folder of a checkpoint made by an earlier run: the steps that were done are skipped and the others run. Give the same scope and limit parameters, `-Redact` setting, tenant and script version; a checkpoint that does not match is refused. The skipped steps are as old as the checkpoint, and the report says so. |

### Advanced

Rarely needed: the framework checklist, the thresholds of a few findings, the request timeout and the endpoint overrides.

| Parameter | Default | Purpose |
|---|---|---|
| `-ChecklistPath` | `PPCS-Checklist.csv` next to the script | Framework checklist. When you do not give the parameter and the file is not next to the script, the copy built into the script is used; a path you give that does not exist is refused. Items that are not automated are listed as manual checks, coverage is calculated and each finding without its own severity takes the checklist priority. The Run parameters table in the appendix and `run-summary.json` show which source was used. |
| `-StaleDays` | `365` | Age after which an app, flow, published agent or widely shared app counts as dormant when not modified. |
| `-DefaultEnvironmentAssetWarnThreshold` | `25` | Apps, flows, agents and sites in the default environment above which it is flagged. |
| `-DeveloperEnvironmentDeadline` | `2026-12-15` | The date Microsoft starts to suspend existing unmanaged developer environments, which the report shows under Dates that matter. Microsoft Learn lists 15 December 2026 (that date has passed) and deletion from 15 January 2027 ([Important changes coming](https://learn.microsoft.com/en-us/power-platform/important-changes-coming#deprecation-of-unmanaged-developer-environments-and-the-power-apps-developer-plan)). Change it only when Learn lists a different date. |
| `-ApiTimeoutSec` | `300` | Maximum wait in seconds for each API request, including each page. Must be a positive integer. A timed-out request is logged as a failure and dependent findings are Not verified; other checks continue. Increase the limit for unusually slow reads. This is not a deadline for the entire review or for the asynchronous Copilot Credit report operation. |
| `-PowerPlatformApiHost`, `-BapApiHost`, `-GraphHost`, `-BapResource` | `api.powerplatform.com`, `api.bap.microsoft.com`, `graph.microsoft.com`, `https://service.powerapps.com` | Endpoint overrides, for example for sovereign clouds (not tested). |

Parameters must be named: `.\Invoke-PPCSReview.ps1 .\out` is refused (write `-OutputPath .\out`) instead of being taken as a parameter. Numbers are range-checked when the script starts. The limits that mean "no limit" at `0` (`-MaxDataverseEnvironments`, `-MaxEnvironmentSettingsCalls`, `-MaxEntitlementEnvironments`, `-MaxAppSharingEnvironments`) and `-FlowRunSampleLimit` and `-DefaultEnvironmentAssetWarnThreshold` accept `0`; every other number (`-MaxAgentComponentsPerEnvironment`, `-MaxFlowDefinitionsPerEnvironment`, `-MaxTeamsPerEnvironment`, `-UsageLookbackDays`, `-StaleDays`, `-TopN`, `-EvidenceRowLimit`, `-ApiTimeoutSec`) must be 1 or more, because 0 would read nothing, and `-MaxHistoryRuns` must be 1 to 1000.

### Scan limits and large tenants

By default the script scans **every** environment. Four limits count environments, and `0` (the default) means no limit; a number limits the scan and always takes the Default environment first, then Production, Sandbox and the rest (each group by name; for app sharing, the environments with the most apps first):

| Limit | Default | What it limits |
|---|---|---|
| `-MaxDataverseEnvironments` | `0` (all) | Environments in the eleven Dataverse steps (auditing, System Administrators, access review, teams, business units and column security, agent author roles, application users, service endpoints and variables, agent topics, flow definitions, agent access control, environment security settings). |
| `-MaxEnvironmentSettingsCalls` | `0` (all) | Environments whose management settings (14.1, 11.2, 11.8 and the others) and Managed Environment settings (7.1) are read. |
| `-MaxEntitlementEnvironments` | `0` (all) | Environments whose Copilot credit entitlements (15.2) are read. |
| `-MaxAppSharingEnvironments` | `0` (all) | Environments whose app sharing counts (18.2, 18.3) are read. |

Other limits that stay as they were: `-FlowRunSampleLimit` (100 flows), `-MaxAgentComponentsPerEnvironment` (2000), `-MaxFlowDefinitionsPerEnvironment` (300), `-MaxTeamsPerEnvironment` (500) and `-EvidenceRowLimit` (500 rows per CSV; the report shows 50 and says "Showing the first 50 of N"). The script also stops paging after a fixed number of pages (for example 2,000 agents, 200 guest users and 500 members of a team in an environment) and reads at most 100,000 rows of one inventory query; each of these says so in the limitations when it bites.

**What it costs.** The environments are scanned one after the other, so the time is about the number of calls times the time one call takes. On a made-up tenant (no network, so the calls are counted exactly) the Dataverse steps make about 31 calls for each environment, and the settings, credit entitlement and app sharing steps about 3 more. An environment that refuses the call (HTTP 403) or does not answer costs 2 calls in all, not 31, because the later steps skip it; one that answers with a server error costs the retries of those 2 calls. The script's own work (reading the answers and building the rows) added about 0.1 s for each environment on PowerShell 7.

| Environments scanned | Calls in the whole run | If a call takes 0.25 s | If a call takes 0.5 s |
|---|---|---|---|
| 10 | 527 | about 2 minutes | about 4 minutes |
| 50 | 1,847 | about 8 minutes | about 15 minutes |
| 200 | 6,965 | about 29 minutes | about 58 minutes |
| 500 | 17,213 | about 72 minutes | about 143 minutes |

The call counts are measured; the times are that arithmetic, not a measurement, because the time of a call depends on your tenant and region (the `Ms` column of `api-log.csv` shows what yours took: multiply its average by the call count). Add about 1 minute for every 500 environments for the script's own work.

**What you see.** When more than 25 environments will be scanned the console says so before the first environment (`Dataverse checks will scan all 84 environments, one at a time: about 3,046 calls in all, about 13 to 25 minutes if a call takes 0.25 to 0.5 s. To limit it, run with -MaxDataverseEnvironments <n>.`; the numbers are the estimate of the table above, so they say "about"), each step prints `<step>: 41 of 84 environments done, 12m 05s elapsed...` every 15 seconds, and the Dataverse checks end with `Dataverse checks covered all 84 environments.` When an environment refuses the read the console adds `Dataverse checks read 83 of 84 environments; 1 refused or did not answer (HTTP 403 x1), so that environment is not covered.` A refused, throttled or timed-out environment is recorded for that environment only and the scan carries on.

**When a limit bites.** With `-MaxDataverseEnvironments 10` on 84 environments the console says at the start of the Dataverse checks `Dataverse checks will cover 10 of 84 environments (-MaxDataverseEnvironments 10). Default, production and sandbox environments come first. To scan all of them, run with -MaxDataverseEnvironments 0.` and says the same at the end (`... covered 10 of 84 ...`). Every finding of those steps is labeled Sample and carries `Showing 10 of 84 environments (-MaxDataverseEnvironments 10).` (in `report.html` under what the finding says and above its evidence, in `report.docx` under what the finding says), and the HTML summary, the Word summary, the PowerPoint deck and the appendix (**Scan coverage**) show a Coverage notice. **Appendix > Getting more coverage**, the `Not verified:` or `Scan limits:` list in the RESULT block at the end of the run and `CoverageGaps` in `run-summary.json` list the limit as a cause (`Scan limit`, with the parameter and the value that scans everything).

 `run-summary.json` also has a `Coverage` block with one record per step, whether or not a limit bit: `Key`, `Step`, `Unit`, `Scanned`, `Total`, `Cap`, `Parameter`, `Truncated` and `WhatToDo`, so a pipeline can read it. A scan limit is a coverage gap, not a gap in the tenant, so it never changes the exit code of `-FailOn`; the console adds `Gate note: 1 scan limit(s) were reached, so the verdict covers only what was scanned`. In the drift report, a step that covered a different number of environments than in the previous run is called out at the top (`Coverage changed between runs: ...`), because the findings of the environments that only one run scanned are not drift; an earlier run summary without a `Coverage` block is read from the limits it ran with (the old default was 10 Dataverse environments).

**Very large tenants.** Run the first review with a limit (for example `-MaxDataverseEnvironments 50`) to see the picture, then run without one, unattended, for example overnight or as a scheduled pipeline step (see [Running in a pipeline](#running-in-a-pipeline)). `-SkipDeepScan` leaves out the agent topic and flow definition scans (the heaviest reads), `-ApiTimeoutSec 60` stops one stalled request from holding a step for up to five minutes, and a throttled call waits for the time the service names and retries up to four times. The steps do not run in parallel.

## Supported platforms

| Where you run it | Status |
|---|---|
| **PowerShell 7 on Windows** | Supported: the required setup, and the only one that CI runs. Every test in this repository runs on PowerShell 7 on a Windows runner. |
| **Windows PowerShell 5.1** | Not supported. The script stops at once with exit code 1 and a message that gives the install command for PowerShell 7 (`winget install --id Microsoft.PowerShell --source winget`). See [Installing PowerShell 7](#installing-powershell-7). |
| **PowerShell 7 on Linux** | Tested against a mocked tenant only, by hand and not in CI. `tools\Test-EndToEnd.ps1` runs the whole review against a made-up tenant with no sign-in and no network, and it passed all 108 of its checks on Ubuntu 24.04 under WSL with PowerShell 7.6 (run on 16 December 2026): the review, the HTML, Word and PowerPoint documents, the CSV and JSON files and the exit codes all worked. The sign-in has not been verified against a live tenant on Linux. Use `/` in paths (`./Invoke-PPCSReview.ps1`), and skip `Unblock-File` and `Set-ExecutionPolicy` ([Setup in detail, step 3](#3-allow-the-downloaded-script-to-run-if-needed)), which are Windows features. The `MSCommerce` module that `-UseAdminModules` can use runs on Windows only (the script says so in that finding). `-OpenReport` uses `Start-Process`, which has not been tested on Linux: when the report cannot be opened the script prints a warning with the path and the exit code does not change, so open `report.html` yourself. |
| **PowerShell 7 on macOS** | Not tested. |
| **Azure Cloud Shell and other hosts** | Not tested. |

No Office, Node, Python or extra module is needed to run a review. The Word report and the PowerPoint deck are written by the script itself.

## Access required

The script only reads. A person signs in with delegated permissions (the table below). An application signs in with a certificate or a secret (`-AuthMethod Certificate` or `ClientSecret`) and has no delegated permissions: it needs a Power Platform role, Microsoft Graph application permissions and a Dataverse application user, set up once, as [Unattended sign-in as an application](docs/service-principal.md) describes (with the checks each one enables). Earlier versions of this script reported that the inventory API returns 403 to a service principal; whether the Power Platform reader role changes that has not been tested against a live tenant, so run an application sign-in once by hand before you rely on it. Anything the signed-in user or the application cannot read is reported as **Not verified** rather than guessed.

| Data source | What the script reads | Minimum access | If access is missing |
|---|---|---|---|
| Power Platform API (`api.powerplatform.com`) | Inventory of apps, flows, agents, Power Pages sites, the connector catalog (tier, publisher, deprecation and release stage, in the same call) and environments; environment management and settings; governance rule sets and cross-tenant connection reports; advanced connector policies (the `governance/ruleBasedPolicies` list and its assignments, for the Data policies page; one optional read each, with the same sign-in and no extra permission); Advisor recommendations; licensing (capacity, billing policies and, as an optional read, the environments each policy covers, Copilot credit entitlements and consumption); flow runs; app sharing counts; the tenant-wide role assignments and role definitions of Power Platform role-based access control (preview) | Power Platform Administrator or Global Administrator. Credit consumption by agent (18.6, 18.7) is read from the Copilot Credit usage report when the older entitlement insight call is refused, and that report needs a signed-in user with the Global Administrator, Power Platform Administrator or Dynamics 365 Administrator role. The role assignments (2.1) need the delegated permission `Authorization.Read` and, for the signed-in user, the role-based access control permission `Authorization.RoleAssignments.Read` at the tenant scope (the built-in Power Platform Reader role includes every permission that ends with `.Read`); the default sign-in client may not carry that consent. See [Permissions and consent](#permissions-and-consent). **As an application:** the Power Platform reader role on its service principal (role-based access control, preview), which also covers the role assignments; this API takes no application permissions, and the usage report accepts a signed-in user only. | Affected checks are Not verified. Inventory-based checks need this access. The advanced connector policies are missing from the Data policies page, which says so and does not call any environment unprotected because of it. Without the role assignments, finding 2.1 says so and the People and access page says Not read for them. |
| Business Application Platform (`api.bap.microsoft.com`) | Tenant settings, tenant isolation, data policies, Managed Environment settings, and each environment's Dataverse URL when the environment management call of the Power Platform API is refused for the sign-in. Best effort: there is no `api.powerplatform.com` equivalent yet. | Power Platform Administrator or Global Administrator. **As an application:** none is requested. The API accepts an application only after a registration that gives it Power Platform Administrator permissions (not read-only), so these checks are Not verified in an app-only run ([why](docs/service-principal.md#why-the-bap-checks-stay-not-verified)). | Not verified. Skip with `-SkipLegacyApis`. |
| Microsoft Graph (`graph.microsoft.com`) | Admin role assignments and PIM eligibility, Conditional Access policies, owner lookup for orphaned assets (the same lookup supplies the owner names in the evidence tables; no extra permission) | Global Reader (or another directory reader role) plus delegated `Directory.Read.All`, `RoleManagement.Read.Directory` and `Policy.Read.All` with admin consent. **As an application:** the same three as application permissions with admin consent (`Directory.Read.All` also covers the user lookup). | Not verified. Skip with `-SkipEntra`. |
| Microsoft Graph, Microsoft 365 Copilot (`graph.microsoft.com`, mostly beta) | Copilot Cloud Policy settings (web search, image generation, the open file, Copilot Chat pinning, Admin Copilot), limited mode in Teams meetings, enhanced personalization, Copilot Credits spending policies with their services, groups and alerts, the tenant credit balance, the credits used last month by funding class, the Microsoft 365 agent catalog and its pending requests, the Copilot licenses (the service plans in `subscribedSkus`) and, as optional reads after the license read, the subscriptions behind the license SKUs (`directory/subscriptions`) and the Microsoft 365 Copilot usage report (when each licensed person last used Copilot) | A role that can read them, such as AI Administrator or Global Reader (Microsoft Learn lists the roles for each endpoint), plus these delegated permissions with admin consent: `CopilotPolicySettings.Read`, `CopilotSettings-LimitedMode.Read`, `PeopleSettings.Read.All`, `CopilotCostManagement-Policy.Read.All`, `CopilotCostManagement-Assignment.Read.All`, `CopilotCostManagement.Read.All` (the funding report also accepts the narrower `CopilotCostManagement-Reports.Read.All`), `CopilotPackages.Read.All` and `LicenseAssignment.Read.All` (or `Directory.Read.All`); the optional subscriptions read needs `Organization.Read.All` (or `Directory.Read.All`) with Global Reader or Directory Readers; the usage report needs `Reports.Read.All` with a Microsoft Entra role that can read usage reports (for example Reports Reader or AI Administrator; Global Reader is not on Microsoft Learn's list). The agent catalog also needs a Microsoft Agent 365 license. **As an application:** the application permissions listed in [docs\service-principal.md](docs/service-principal.md#microsoft-graph-application-permissions-by-check), including `Reports.Read.All` for the usage report and `CopilotCostManagement-Reports.Read.All` for the funding report; the Cloud Policy settings and limited mode in Teams meetings list no application permission, so an app-only run cannot read them. | Each data source is Not verified, one finding per source (five Cloud Policy settings that all fail the same way are one finding). Skip with `-SkipM365Copilot` (`-SkipEntra` skips them too); `-SkipSeatActivity` skips only the usage report. |
| Dataverse Web API (one call set per environment) | Auditing and retention, System Administrators, teams, team members and their roles, business units, column security, conversation transcripts and their deletion jobs, solutions and publishers, role members, application users, service endpoints, environment variable definitions (names and types, never values), environment security settings, agent access settings, agent topics and knowledge, flow definitions | A security role that can read those tables in each scanned environment, typically System Administrator. Tenant admins must elevate themselves in each environment first. A user with a narrower read scope sees fewer rows, so counts are what the signed-in user can read. **As an application:** an application user in each environment, with a security role that can read those tables. | That environment is Not verified. Skip with `-SkipDataverse` or limit the scan with `-MaxDataverseEnvironments`. |
**The Spend and capacity page's optional reads.** The page adds up what the capacity, credit, license and policy checks already read, and it makes two more reads. Both use a host and a sign-in the run already uses, are not retried when the service answers with a server error, add no finding and change no score, and when one is refused the page says Not read for what it would have added and goes on.

- **The environments of each billing policy** (`licensing/billingPolicies/{id}/environments`, Power Platform API) say which environments are on pay-as-you-go. They use the same Power Platform sign-in as the billing policy list, for at most 100 policies, and one refusal (HTTP 401, 403 or 429) stops the rest. Without them the page counts the environments whose Copilot credit entitlement shows pay-as-you-go use instead.
- **The subscriptions behind the license SKUs** (`directory/subscriptions`, Microsoft Graph v1.0) add the subscription status, the trial flag and the next change date to each license. They need the delegated permission `Organization.Read.All` (the least privileged one; `Directory.Read.All` also works) with Global Reader or Directory Readers (Microsoft Learn: [List subscriptions](https://learn.microsoft.com/en-us/graph/api/directory-list-subscriptions?view=graph-rest-1.0)). The read runs only after the license read (finding 18.9) worked, so `-SkipEntra`, `-SkipM365Copilot` and `-AuthMethod Token` skip it. If it is refused, the Licenses table and `licenses.csv` show Not read for those columns and nothing else changes.
- **The connector catalog** read of the inventory now also asks for each connector's release stage, in the same call and with the same permission, so the Estate page can mark preview connectors and `connector-usage.csv` has the release stage.

**The cost, seat and access reads.** Three checks read what the Spend and capacity and the People and access pages used to list as not read. Each one only reads, uses a host and a sign-in the run already uses, is made with `-NoServerRetry` (a server error is not retried), and when the service refuses it the finding is Not verified with the consent to add and the page says Not read. A 200 answer that does not have the documented shape is Not verified too, never "none".

- **Seat activity** (finding 18.9: `copilot/reports/getMicrosoft365CopilotUsageUserDetail(period='D28')`, Microsoft Graph v1.0). It says when each person who holds a Microsoft 365 Copilot license last used Copilot, so the review can count the assigned seats with no activity in the period (`-SeatActivityDays`, default 28). It needs the delegated permission `Reports.Read.All` with admin consent and one of the Microsoft Entra roles that [Microsoft Learn lists for usage reports](https://learn.microsoft.com/en-us/microsoft-365/copilot/extensibility/api/admin-settings/reports/copilotreportroot-getmicrosoft365copilotusageuserdetail) (for example Reports Reader or AI Administrator). The report is about 48 hours behind. When your tenant conceals user names in reports (Microsoft 365 admin center > Settings > Org settings > Services > Reports), the report holds hashes, so the review reports counts only and says so. It runs only when the license read found assigned Copilot seats, and `-SkipSeatActivity` leaves it out.
- **Credits by funding class** (finding 15.2: `copilot/costManagement/usageReports/fundingUsageRecords?month=YYYY-MM`, Microsoft Graph beta, preview). It splits the Copilot Credits consumed in the last complete UTC month into prepaid, pay-as-you-go, unbilled overage and non-billable. It needs `CopilotCostManagement-Reports.Read.All` (or `CopilotCostManagement.Read.All`) with a role such as Billing Administrator or Global Reader. It returns credits only: [Microsoft Learn](https://learn.microsoft.com/en-us/microsoft-365/copilot/extensibility/api/admin-settings/cost-management/usage-reports-overview) says the usage reports do not return currency, invoice, price or settlement amounts.
- **Power Platform role assignments** (finding 2.1: `authorization/roleAssignments` and `authorization/roleDefinitions`, Power Platform API, preview, api-version `2024-10-01`). It lists who holds Owner, Contributor or RBAC Administrator for the whole tenant, which the People and access page shows. It runs with `-SkipEntra` too (the Power Platform sign-in is enough), but then the principals are not named, because the names come from Microsoft Graph (the `directoryObjects/getByIds` lookup that the owner names use, here for groups as well; it needs no new permission). The permissions are in [Permissions and consent](#permissions-and-consent).

**Optional components.** Nothing here is needed for the default sign-in.

- `Az.Accounts`, for `-AuthMethod Az`.
- With `-UseAdminModules`, three modules that must already be installed: `MSCommerce` (Windows only; the Global Reader, Billing Administrator or Global Administrator role) for self-service purchase, `MicrosoftTeams` (an account that can read Teams policies, for example a Teams Administrator) for the Copilot policies in Teams, and `Microsoft.PowerApps.Administration.PowerShell`, which is tried for data policies (`Get-DlpPolicy`) only when the BAP endpoints do not answer.
- Without the switch no module is imported and no module sign-in window opens, so a pipeline or scheduled run never waits for one. When the data policy endpoints fail and the Power Apps admin module is installed, the report lists a limitation that names the switch.
- The script only imports a module that is already installed, never installs one, runs only read cmdlets (`Get-DlpPolicy`, `Get-MSCommerceProductPolicies`, `Get-CsTenant`, `Get-CsTeamsMeetingPolicy` and `Get-CsTeamsCallingPolicy`) after the module's own sign-in, and does not sign a module out afterward, so sign out yourself if you do not want to keep the session.
- The MSCommerce module has no tenant parameter, so its result is for the tenant of the account that signed in to it, and the report lists that as a limitation. The MicrosoftTeams module is checked against the tenant under review (`Get-CsTenant`).
- All of these work in PowerShell 7: `Az.Accounts` and `MSCommerce` (3.0.1) declare PowerShell 7 support in their manifests (`CompatiblePSEditions` Core and Desktop), and [Microsoft Learn](https://learn.microsoft.com/en-us/microsoftteams/teams-powershell-install) lists `MicrosoftTeams` for Windows PowerShell 5.1 and PowerShell 7.2 or later. The one to know about is `Microsoft.PowerApps.Administration.PowerShell`: [Microsoft Learn](https://learn.microsoft.com/en-us/power-platform/admin/powerapps-powershell) documents it for Windows PowerShell 5.x only, because it is built on the .NET Framework. Version 2.0.219 imports and loads its sign-in library in PowerShell 7.7.1, but its sign-in could not be verified there without a tenant. It is only the last-resort fallback for data policies, so nothing else depends on it: when it fails, the failure is logged in `api-log.csv` and the data policy finding stays Not verified.

**About the default sign-in.** Device code sign-in uses `-ClientId`, which defaults to the public Microsoft Azure PowerShell client (`1950a258-227b-4e31-a9cf-717495945fc2`, listed in [Commonly used Microsoft first-party services](https://learn.microsoft.com/en-us/power-platform/admin/apps-to-allow)). The script asks for `/.default` scopes for each resource, so what it can read depends on the consent your tenant has granted to that client. If the Entra checks return 403, supply your own public-client app registration with `-ClientId` (optional; see [Using your own app registration](#using-your-own-app-registration-optional)), or use `-AuthMethod Az`. That path has not been tested with every tenant configuration.

**About the Copilot permissions.** The Microsoft 365 Copilot checks need delegated permissions that the default client may not have consent for. Microsoft Learn notes that some `CopilotCostManagement-*` permissions might not appear in the Microsoft Entra admin center permission picker yet, and describes requesting them by their full scope name (for example `https://graph.microsoft.com/CopilotCostManagement-Policy.Read.All`) in an administrator consent request for your own app registration. Supply that app with `-ClientId`, or skip these checks with `-SkipM365Copilot`. Several of these endpoints are Microsoft Graph beta, which Microsoft can change, so a result that does not have the documented shape is reported as Not verified rather than as "not configured". The script has not been run against a live tenant with these permissions, so check `api-log.csv` after your first run to see which calls worked.

### Using your own app registration (optional)

`-ClientId` is optional for a person's sign-in. Leave it out and the script signs in with the default client described above. Supply your own public-client app registration only when that client lacks consent for something you want read, most often the Microsoft 365 Copilot permissions. Only device code sign-in uses `-ClientId` this way; `-AuthMethod Az` and `-AuthMethod Token` ignore it. With `-AuthMethod ClientSecret` or `Certificate`, `-ClientId` is required and is a different kind of app registration: a confidential client that signs in with a secret or a certificate, with **Allow public client flows** set to **No**, no delegated permissions and no person at the keyboard (see [Unattended sign-in as an application](docs/service-principal.md)). The rest of this section is about the device code client.

The script signs in to the Power Platform API first, then asks for a token for each other resource it reads (Microsoft Graph, the BAP API and each Dataverse environment) with the same client, always as `<resource>/.default`. Microsoft Learn says a `.default` token carries the delegated permissions that were granted to the client for that resource ([Scopes and permissions in the Microsoft identity platform](https://learn.microsoft.com/en-us/entra/identity-platform/scopes-oidc)), so your app needs:

- **Allow public client flows** set to **Yes** (Authentication > Advanced settings), because device code sign-in uses a public client. See [Desktop app that calls web APIs: Code configuration](https://learn.microsoft.com/en-us/entra/identity-platform/scenario-desktop-app-configuration).
- **Delegated permissions with admin consent on every resource whose checks you want:** the Microsoft Graph permissions in the table above, plus delegated permissions for the Power Platform API, the BAP API and Dataverse ([Permissions and consent](#permissions-and-consent) lists the Power Platform API permissions by finding). The first sign-in asks for the Power Platform API, so an app with no permissions on it may not be able to sign in. For any other resource where the app has none, no token is issued and that resource's checks are Not verified. A Power Platform API call whose permission is missing answers HTTP 403, and the finding names the permission; see [My app registration still gets 403](#my-app-registration-still-gets-403).

Then pass the **Application (client) ID** of your app (the value below is a placeholder):

```powershell
.\Invoke-PPCSReview.ps1 -TenantId "contoso.onmicrosoft.com" -ClientId "00000000-0000-0000-0000-000000000000"
```

This route has not been tested with every tenant configuration. If you only want the review without the Copilot checks, skip the app registration and run with `-SkipM365Copilot`.

### Permissions and consent

Which delegated permission or role each group of calls needs, and which findings depend on it. A permission name appears only where Microsoft Learn (the [Power Platform API permission reference](https://learn.microsoft.com/en-us/power-platform/admin/programmability-permission-reference)) or this script names it; where Learn lists none, the table says so. A refused call is always Not verified, never a pass. The finding's Detail and the `Error` column of `api-log.csv` show the service's own answer, for example `HTTP 403 Forbidden - InsufficientDelegatedPermissions: ... Application missing required delegated permissions: EnvironmentManagement.Environments.Read`. When the service names a missing permission, the Recommendation says how to add it. When any call to `api.powerplatform.com` was refused, the report's Limitations list the delegated permissions that the token of that run carried.

**This table is for a person's sign-in.** An application (`-AuthMethod ClientSecret` or `Certificate`) has no delegated permissions: the Power Platform API gives it access through the Power Platform reader role (Microsoft Learn: the API uses delegated permissions only, and a service principal gets a role instead), Microsoft Graph through application permissions with admin consent, and each Dataverse environment through an application user. [Unattended sign-in as an application](docs/service-principal.md#microsoft-graph-application-permissions-by-check) maps each Graph call to its application permission and says which reads no application permission exists for.

| Calls | Delegated permission or role | Findings |
|---|---|---|
| Power Platform API, inventory (`resourcequery/resources/query`) | `ResourceQuery.Resources.Read` | Inventory findings, for example 3.2, 7.4, 8.1, 9.1 |
| Power Platform API, `environmentmanagement/environments` | `EnvironmentManagement.Environments.Read` | 3.8 Environment security groups, and the environment list the other checks use |
| Power Platform API, `environmentmanagement/environments/{id}/settings` | `EnvironmentManagement.Settings.Read` | 14.1, 11.8, 7.5, 7.9, 9.6, 6.6 |
| Power Platform API, `governance/crossTenantConnectionReports` | `Governance.CrossTenantConnectionReports.Read` | 2.5 Cross-tenant connection reports |
| Power Platform API, `governance/ruleSets` | None listed in the permission reference | 3.7 Environment group rules |
| Power Platform API, `analytics/advisorRecommendations` | `Analytics.AdvisorRecommendations.Read` | 2.6, 18.1, 18.2, 18.3, 18.8, 18.9 |
| Power Platform API, `authorization/roleAssignments` and `authorization/roleDefinitions` (role-based access control, preview) | Delegated `Authorization.Read` (the calling application's grant) and, for the signed-in user, the role-based access control permission `Authorization.RoleAssignments.Read` at `/tenants/{tenantId}`; the role-definition list uses the same permission. The built-in Power Platform Reader role includes every permission that ends with `.Read`. | 2.1 Power Platform role-based access control, and the People and access page |
| Power Platform API, `licensing/billingPolicies` | `Licensing.BillingPolicies.Read` | 15.2 Billing policies |
| Power Platform API, `licensing/billingPolicies/{id}/environments` (optional read) | None named in the REST reference, which lists only `.default`. It uses the same sign-in as the billing policy list. | The Spend and capacity page (environments on pay-as-you-go) |
| Power Platform API, `licensing/tenantCapacity`, `licensing/storageWarning` and `licensing/environments/{id}/entitlements` | None named for these calls in the permission reference or the REST reference (which lists only `.default`) | 15.3 Tenant capacity, 15.2 Copilot credit controls per environment |
| Power Platform API, `copilotstudio/licensing/reports/FeatureDetailsPerResource` (Copilot Credit usage report, public preview) | A signed-in user (not a service principal) with the Global Administrator, Power Platform Administrator or Dynamics 365 Administrator role; the REST reference lists only `.default`. Sovereign clouds are not supported. | 18.6 and 18.7, when the call in the next row is refused |
| Power Platform API, `licensing/entitlements/MCSMessages/resources` (entitlement insight) | None listed in the permission reference. The REST reference marks the call deprecated and lists only `.default`. | 18.6 and 18.7 |
| Power Platform API, `powerautomate/environments/{id}/flowRuns` and `powerapps/environments/{id}/apps` | The permission reference defines `PowerAutomate.Flows.Read` and `PowerApps.Apps.Read` for these namespaces | 18.4, 18.5 (flow runs); 18.2, 18.3 (sharing counts) |
| BAP (`api.bap.microsoft.com`, token for `https://service.powerapps.com`) | Power Platform Administrator or Global Administrator; the sign-in client needs consent for that resource | 2.3, 2.5, 4.1, 7.1 and the Dataverse URL fallback |
| Microsoft Graph, directory | Global Reader (or another directory reader role) plus `Directory.Read.All`, `RoleManagement.Read.Directory` and `Policy.Read.All` | 2.1 (role assignments and eligible assignments, which the People and access page lists), 5.1, 5.8 |
| Microsoft Graph, Microsoft 365 Copilot | The roles and delegated permissions in [Access required](#access-required) (`CopilotPolicySettings.Read`, `CopilotSettings-LimitedMode.Read`, `PeopleSettings.Read.All`, `CopilotCostManagement-*`, `CopilotPackages.Read.All`, `LicenseAssignment.Read.All`) | 2.3 and 9.6 (cloud policies, limited mode, enhanced personalization), 15.2 (spending policies, credit balance), 1.7 (agent catalog), 18.9 (licenses) |
| Microsoft Graph, `copilot/costManagement/usageReports/fundingUsageRecords` (beta, preview) | Delegated `CopilotCostManagement-Reports.Read.All` (least privileged) or `CopilotCostManagement.Read.All`, with a role such as Billing Administrator or Global Reader | 15.2 Copilot Credits used by funding class (Microsoft 365), and the Spend and capacity page |
| Microsoft Graph, `copilot/reports/getMicrosoft365CopilotUsageUserDetail` (optional read, after the license read) | Delegated `Reports.Read.All` with a Microsoft Entra role that can read usage reports (for example Reports Reader or AI Administrator; Microsoft Learn lists the roles) | 18.9 Microsoft 365 Copilot seat activity, and the Spend and capacity page (idle seats) |
| Microsoft Graph, `directory/subscriptions` (optional read, after the license read) | Delegated `Organization.Read.All` (least privileged) or `Directory.Read.All`, with Global Reader or Directory Readers | The Spend and capacity page (subscription status, trial flag and next change of each license) |
| Dataverse (one call set per environment) | A security role in that environment, typically System Administrator | The findings read from Dataverse, for example 5.4, 6.2, 8.6, 9.7, 9.8 |

**Why 18.6 returned HTTP 403.** The script first calls the entitlement insight route `GET licensing/entitlements/MCSMessages/resources`. Its request matches the Microsoft Learn reference (path, `fromDate`, `toDate`, `pageSize`, `api-version=2024-10-01`), so the path is not wrong, but Microsoft Learn marks the call deprecated, lists only `.default` for it and defines no delegated permission that you could add for it. Microsoft sample code reports the same symptom for this route (HTTP 403 with an empty body, with an admin-consented app registration of its own and a Global Administrator, and success only from a client that the service pre-authorizes; see [ConsumptionCentral-for-Microsoft-Copilot, experimental](https://github.com/microsoft/ConsumptionCentral-for-Microsoft-Copilot/blob/main/experimental/README.md)). That is not documented on Microsoft Learn and has not been reproduced here, so treat it as likely rather than certain. Adding permissions to your app registration is therefore not documented to change this result. Microsoft Learn documents a different route for the same data, the [Copilot Credit usage reports API](https://learn.microsoft.com/en-us/power-platform/admin/programmability-tutorial-download-copilot-credit-usage-reports) (public preview): submit a report, wait for the service (often about five minutes), download it. When the older call answers 401, 403 or 404, the script now requests that report once (`-SkipCreditReport` turns this off), and 18.6 and 18.7 are read from it. It needs a signed-in user with the Global Administrator, Power Platform Administrator or Dynamics 365 Administrator role; service principals and sovereign clouds are not supported. If both routes fail, 18.6 shows what each one answered, and the same numbers are in the Power Platform admin center under Licensing > Copilot Studio. The report is requested with a POST because the service builds it in the background; it reads consumption and changes nothing in the tenant, but report requests count toward the service's protection limits, so the script sends one and never retries it.

#### My app registration still gets 403

Work through these in order. The first step usually says which one applies.

1. **Read the message.** Open the Not verified finding or `api-log.csv` (the `Error` and `RequestId` columns). `InsufficientDelegatedPermissions` and `missing required delegated permissions: <name>` mean the token does not carry that permission: continue with steps 2 to 4. A 403 with no message (`The service returned no error details`) means the service did not say why: continue with steps 5 to 7.
2. **Check which client signed in.** Only the default device code sign-in uses `-ClientId`. `-AuthMethod Az` signs in with the Azure PowerShell client and `-AuthMethod Token` uses the token you give it; neither uses your app registration, and the permissions of the default client cannot be edited. Use `-AuthMethod DeviceCode` with `-ClientId <your application ID>`.
3. **Add the permission and consent.** In your app registration open **API permissions > Add a permission > APIs my organization uses**, search for **Power Platform API** and select the entry whose application ID is `8578e004-a5c6-46e7-913e-12f58912df43` (Microsoft owns this app; do not register your own app for it). Add the delegated permission the message names (the table above lists them by namespace), then select **Grant admin consent**. If the Power Platform API is not in the list, create its service principal first: `az ad sp create --id 8578e004-a5c6-46e7-913e-12f58912df43` (or `New-MgServicePrincipal -AppId 8578e004-a5c6-46e7-913e-12f58912df43`). Steps and troubleshooting are in [Authentication](https://learn.microsoft.com/en-us/power-platform/admin/programmability-authentication-v2). If you use Conditional Access, or the enterprise application has **Assignment required** set to **Yes**, the sign-in (or the token) can also be blocked until the user is assigned or the policy excludes the app.
4. **Sign in again.** An access token carries the permissions that were consented when it was issued. The script keeps tokens in memory only and signs in again each run, so run the script again after you grant consent; with `-AuthMethod Az`, run `Disconnect-AzAccount` and `Connect-AzAccount` first so a new token is issued. The Limitations of the report list the delegated permissions the token of the run carried, so you can compare them with the table above.
5. **Check the role.** The signed-in user needs the Power Platform Administrator or Global Administrator role (and for the Copilot Credit usage report, Dynamics 365 Administrator is accepted too). Microsoft Learn says these roles must be assigned to the user directly: a role that comes from a security group is not supported, and a Dynamics 365 Administrator sees only environments whose security group they belong to. Activate the role first if you use Privileged Identity Management.
6. **Check the public client setting.** The device code flow needs the app registration to be a public client: **Authentication > Advanced settings > Allow public client flows = Yes** (without it the sign-in fails with `AADSTS7000218`, see [Error AADSTS7000218](https://learn.microsoft.com/en-us/troubleshoot/entra/entra-id/app-integration/confidential-client-application-authentication-error-aadsts7000218)).
7. **18.6 and 18.7 only.** See "Why 18.6 returned HTTP 403" above: adding permissions does not fix the older call. Sign in as a user with the Global Administrator, Power Platform Administrator or Dynamics 365 Administrator role so the usage report can be requested, or read the data in the Power Platform admin center.

8. **A sign-in as an application is different.** With `-AuthMethod ClientSecret` or `Certificate`, steps 2 to 4 and 6 do not apply: an application has no delegated permissions, and its app registration is a confidential client (**Allow public client flows** set to **No**). A 403 from the Power Platform API means its service principal has no Power Platform reader role (or the endpoint does not support role-based access for applications yet); a 403 from Microsoft Graph means a missing application permission or admin consent; a 403 from a Dataverse URL means no application user, or no role for it, in that environment. [Unattended sign-in as an application](docs/service-principal.md) has each fix.

If a call still fails, keep the `RequestId` from `api-log.csv` and the exact message (run with `-Redact` before you share the folder) for your support case.

## How a review runs

1. **Sign in** with the chosen method and read the tenant ID from the token.
2. **Load the inventory** (environments, environment groups, agents, apps, flows, Power Pages sites, connector catalog) from the Power Platform API. Each environment's Dataverse URL comes from its environment management call. If that call is refused for your sign-in, the URLs are read from the BAP environment list instead (not with `-SkipLegacyApis`), so the Dataverse checks still run, and the report notes it. When no environment has a Dataverse URL at all, the report says the Dataverse checks did not run.
3. **Run each check step on its own.** A failure in one step becomes a Not verified finding and the run continues. The steps run in this order: environments, environment settings, Managed Environment settings, environment group rules, Advisor recommendations, capacity and billing, tenant settings, tenant isolation, data policies, the data policy and advanced connector policy inventory (the Data policies page), Copilot Studio agents, apps, flows and Power Pages, usage and adoption, Copilot credit controls, owners (Graph), Entra roles and Conditional Access (Graph), Power Platform role assignments (role-based access control), Microsoft Copilot licenses (Graph), Microsoft 365 Copilot seat activity (Graph, optional), Microsoft 365 Copilot admin settings (Graph), Copilot Credits spending policies and Cowork access (Graph), Copilot credit use by funding class (Graph), the Microsoft 365 agent catalog (Graph), with `-UseAdminModules` the self-service purchase policy (MSCommerce module) and the Copilot policies in Teams (MicrosoftTeams module), shadow environments, Dataverse (per environment), Dataverse environment security settings, Dataverse access review, Dataverse teams and team membership, Dataverse business units and column security, agent author roles, application users, service endpoints, environment variables and publishers, agent topics, knowledge and triggers, flow definitions, agent access control and sign-in, and, with `-ExceptionsPath`, accepted risks.
4. **Score and write the report**, the executive overview and the CSV and JSON exports.
5. **Look for earlier runs.** Next to the output folder (or in `-HistoryPath`) the script looks for earlier runs of the same tenant. When it finds one or more it compares them with this run in pairs and writes the tenant configuration drift report. Earlier runs are only read.

The script never changes anything in the tenant. Every call is a read; a few read endpoints (the Resource Query API, listing tenant settings, and two Microsoft Graph lookups) use POST because the service requires it. The Microsoft 365 Copilot checks use GET only.

**What the console shows while it works.** Each step prints one line when it ends: `[14/31] Entra roles and Conditional Access (Graph) ... 8 findings, 0.1 s` (the number of the step, how many findings it added, how many of those are Not verified and how long it took), and, when calls failed in that step, a second line with the counts and causes, for example `2 of 5 calls failed: Permission denied (403) x1, Endpoint or feature not available (404) x1.` A step that makes calls for each environment (the environment and Managed Environment settings, Copilot credit controls, flow runs, app sharing, and every Dataverse step) also prints a line such as `Dataverse teams: 6 of 10 environments done, 1m 05s elapsed...` whenever 15 seconds have passed since the step started or since its last line, so a long step never looks hung and a fast one stays quiet. An inventory query with more than one page prints `Inventory: apps: 2,000 rows read so far, 12 s elapsed...` after each page, and the Advisor, throttling and Copilot Credit report steps print their own lines (see [Troubleshooting](#troubleshooting)). These lines show counts and time only, never an environment name, an address or a token. In a log, a pipeline or any run with redirected output they are plain lines with no color codes, so a transcript keeps them; `-Quiet` leaves them out.

## Output files

Each run writes one folder, `PPCS-Review-<timestamp>` or the folder you gave with `-OutputPath`. **It holds tenant data** (people, environments, agents): store and share it accordingly, or share a copy made with `-Redact`. Run folders that sit side by side are what the drift report reads, so keep them.

### Open first

| File | Contents |
|---|---|
| `report.html` | The full report as one self-contained page that works offline. Microsoft Learn links open in your browser. Written with `-Format All` (the default) or `Html`. |
| `executive-overview.html` | A short page for leadership: the overall risk level, how many of the recommended fixes are urgent or high risk, who has to act and how much work it is. Urgent means Critical severity and high risk means High. Written on every run that writes the HTML report (not with `-Format Docx` or `Pptx`). See [Executive overview](#executive-overview). |
| `drift-report.html`, `drift-history.csv`, `drift-changes.csv` | The tenant configuration drift report: this run combined with the earlier runs of the same tenant found next to this folder (trend, controls that got worse, tenant setting, data policy, admin role, environment and agent changes). Written only when an earlier run is found (see `-HistoryPath`); turned off with `-SkipDrift`. `drift-history.csv` has one row per run with its statistics, and `drift-changes.csv` every change found between consecutive runs (run, compared with, type, check ID, item, change, direction, severity, was, now). The page belongs to the HTML format; the two CSV files are written whatever `-Format` says. See [Tenant configuration drift](#tenant-configuration-drift). |

### Documents to edit and present

| File | Contents |
|---|---|
| `report.docx` | The same report as a Word document: contents, executive summary, roadmap, scorecard, every finding with its evidence, manual checks and the appendix. Built from the same results, so the numbers match this report. For reading, editing and attaching to a customer document. Written with `-Format All` or `Docx`. See [The Word report and the PowerPoint deck](#the-word-report-and-the-powerpoint-deck). |
| `report.pptx` | The same results as a PowerPoint deck with speaker notes, for a readout with leadership. Written with `-Format All` or `Pptx`. |

### Hand-off to the people who fix it

Skipped with `-SkipHandoff` (and by `-Profile Quick`). They name people, so store and share them like the rest of the folder.

| File | Contents |
|---|---|
| `owner-outreach.csv` | One row per asset owner with the assets that need attention and the recommended action, so an admin can notify makers. Assets with no usable owner are in one `No owner` row. Each asset comes with its type, name, environment and reasons. Written when at least one asset needs attention. |
| `workitems-azure-devops.csv`, `workitems-jira.csv` | The open Fail and Warning findings as work items for CSV import into Azure DevOps or Jira, with priority, suggested owner and effort. The columns are Work Item Type, Title, Description, Priority and Tags for Azure DevOps, and Summary, Issue Type, Priority, Description and Labels for Jira; the description has the value, recommendation, why, suggested owner, effort and Microsoft Learn links. |

### Findings and run data

Written whatever `-Format` says.

| File | Contents |
|---|---|
| `findings.csv`, `findings.json` | Every finding with status, severity, confidence and recommendation. Use `findings.json` as the baseline for the next run (`-BaselinePath`). The files also hold the value, detail, why, Microsoft Learn links, suggested owner role, effort and evidence count. |
| `findings-register.csv` | Open gaps in the framework findings-register layout, with Owner / date left blank for the remediation backlog. A suggested owner and effort are added. |
| `run-summary.json`, `api-log.csv` | Scores, KPIs, limitations and parameters for this run, and the log of every API call. `run-summary.json` also has the risk summary (`Risk`: level, urgent and high-risk fixes), the run outcome (`Outcome`: `Class` and `Reasons`), the `-FailOn` gate (`Gate`), the drift summary (`Drift`, when earlier runs were found), the policy inventory summary (`PolicyInventory`), the Not verified findings grouped by cause with one action each (`CoverageGaps`), what each step with a scan limit covered (`Coverage`), the report documents that were written (`ReportFiles`, and `Parameters.Format`) and a block for each page that has one (`Estate`, `Spend`, `People`), with `"Redacted": true` when `-Redact` was used. Request IDs in `api-log.csv` help when opening a support case; a redacted run replaces them, so keep the map if you need them. Later runs read `run-summary.json`, `findings.json`, `environment-profile.csv`, `agent-risk-register.csv` and some evidence files from this folder for the drift report, so keep them. |
| `checklist-coverage.csv` | Every checklist item with its coverage: automated, attempted but unavailable, or manual. |
| `accepted-risks.csv` | Every row of the exceptions file with its state, the findings it accepted, owner, approver and expiry. Written only with `-ExceptionsPath`. |
| `usage-*.csv`, `evidence\*.csv` | Full lists behind the usage tables and the evidence shown under each finding. When the rows are owned resources (agents, apps or flows), the table has an `Owner` column with the owner's display name, and the CSV adds `OwnerId` (the account ID) as the last column. See [Owner names in evidence tables](#owner-names-in-evidence-tables). |

### The data behind the pages

Written whatever `-Format` says. A page and its file are left out when the run read nothing for them. These files name people, environments and assets.

| File | Page | Contents |
|---|---|---|
| `agent-risk-register.csv`, `environment-profile.csv` | Agents, Environments | Full risk views behind the Agents and Environments sections. Both files gain columns at the end; nothing before them changes. `agent-risk-register.csv` adds `CreatedIn`, `Harness`, `Orchestration`, `Model`, `EntraAgentIdentity` (Yes, or Not reported when the inventory does not return the field; never No), `Creator`, `Editors`, `Viewers`, `ToolOperations` and `Connectors`: a field the inventory does not return says Not reported, and none of them changes the risk score. `environment-profile.csv` adds `Creator`, `Created`, `LastModified`, `Description`, `ReleaseChannel`, `KeyManagement`, `EarliestBackup`, `SecurityGroupName` and `CreditsAllocated`: a value that no read returned says Not read. |
| `makers.csv`, `asset-register.csv`, `connector-usage.csv` | Estate | The data behind the Estate page: every maker with what they own, every app, flow, agent and Power Pages site with its owner, dates, sharing, connectors and flags (the page lists the first 500), and every connector in use with its tier, data policy class and the assets, owners and environments that use it. `makers.csv` has one row per maker (an owner account of at least one app, flow, agent or site): status (Active, Disabled, Deleted, Guest, Application, Unknown or Not read), the counts of apps, flows, agents and sites, the environments, the last change and the account ID. `asset-register.csv` has every asset, including those the page leaves out: type and subtype, name, environment and its type, owner and the owner's status, who created it and when, the last change (and what it is based on) and who made it, who it is shared with, connectors, flags and the IDs. `connector-usage.csv` has one row per connector in use: tier, publisher, release stage, how many assets, apps, flows, agents, owners and environments use it, how the data policies classify it (Business, Non-business, Blocked, Varies, No policy or Not read) and notes (deprecated, preview, custom). A value the inventory does not return is Not read, never 0. |
| `privileged-access.csv` | People and access | Who can administer or change production: every holder of an Entra admin role (standing or PIM eligible), of a tenant-wide Power Platform role-based access control role (Owner, Contributor or RBAC Administrator) or of a Dataverse administrator, build or transcript role, directly or through a team, with the place, the role, how it is held and the check that read it. The data behind the People and access page. There is one row for each principal, place, role and way it is held, with the columns `Principal`, `Kind` (User, Guest, Application, Team, Group or Not read), `Where` (the tenant or an environment), `Role`, `How` (Direct, Via team or PIM eligible), `Team` (the team a person holds the role through), `Members` (how many members a team or group has; empty for a group that holds a Power Platform role, because group membership is not read), `SourceCheck` (the check that read it: 2.1 for the Entra and Power Platform roles), `Account`, `PrincipalId`, `EnvironmentType` and `EnvironmentId`. A Power Platform role is named `Power Platform Owner`, `Power Platform Contributor` or `Power Platform RBAC Administrator`, has `Where` set to Tenant and `How` set to Direct, and is listed only when it is held at the tenant scope (narrower scopes, expired assignments and the Reader role are in the evidence of finding 2.1, not here). The page holds the first 2,000 rows and shows 100 at a time; the file holds every row and is written line by line. An account that is only PIM eligible has no name in what the review read, so the page shows it as one row for each role and the file lists every account ID. |
| `capacity.csv` | Spend and capacity | Capacity by type (database, file, log and the others the service returns) with used, total and over in the service unit and in GB, the service status, and where each total comes from. |
| `credit-consumption.csv` | Spend and capacity | Copilot credits consumed in the window by environment, product, feature, channel, model and resource type, with billed and not billed credits (long format), and last month's credits by funding class (prepaid, pay-as-you-go, overage and non-billable). Each part is written only when it was read. Credits to two decimals, where the page shows whole credits. A funding class row has `Dimension` set to `Funding class (last month)`, the class in `Name`, the month in `From` and `To`, and empty `Billed` and `NotBilled` columns. It holds credits only: no price is read. |
| `environment-entitlements.csv` | Spend and capacity | Every entitlement row of every environment that answered: allocation, consumption, overage status, tenant pool and pay-as-you-go use, add-ons and reclaimable storage. |
| `licenses.csv` | Spend and capacity | Every license SKU of the tenant with purchased, assigned and not assigned seats and, when read, the subscription status, trial flag and next lifecycle date, and, for the SKUs that include Microsoft 365 Copilot, the people active and with no activity in the period and the idle seats (at least) from the Microsoft 365 Copilot usage report. The five columns at the end are `CopilotActivityDays`, `CopilotPeopleActive`, `CopilotPeopleNoActivity`, `CopilotSeatsIdleAtLeast` and `CopilotActivityNote`. The usage report is not split by SKU, so every Copilot SKU row holds the same tenant-wide figures (do not add them up), and the note says so. When the report was not read the four numbers are empty, never 0, and the note says why. |
| `billing-policies.csv` | Spend and capacity | Every pay-as-you-go billing policy and, when read, the environments linked to it. |
| `important-dates.csv` | Summary | The dated Microsoft changes that hit environments this review reads, with the count in this tenant, the Microsoft Learn page and the day each date was checked, and the expiry of each accepted risk. Every date is in the file, including those the page leaves out (the next 180 days and the last 30 are shown). |
| `decisions.csv` | Summary | The optional decisions the review evaluates (Managed Environments, sharing limits, the IP firewall, Copilot policies and more): where the tenant stands, the suggested owner and effort, and the finding behind each. Information only; it never changes the score. |
| `data-policies.csv`, `data-policy-connectors.csv`, `data-policy-rules.csv`, `data-policy-assignments.csv`, `environment-effective-policies.csv`, `data-policy-effective-connectors.csv` | Data policies | The data behind the Data policies page: every data policy and advanced connector policy, the connectors and rules in them, where each is assigned, the policies that apply to each environment and the combined result for each policy set. One row per data policy and advanced connector policy with its scope, default group, counts and who changed it (`data-policies.csv`); one row per connector a policy lists with its classification (`data-policy-connectors.csv`); the custom connector URL patterns, connector endpoint rules, action rules and ACP allowed actions (`data-policy-rules.csv`); where each policy is assigned (`data-policy-assignments.csv`); one row per environment with the policies that apply, its status and policy set (`environment-effective-policies.csv`); and the combined result for each connector in each policy set (`data-policy-effective-connectors.csv`, written for the 60 largest policy sets). A file is not written when it would be empty. |

On the Spend and capacity files, a number that was not read is an empty cell, never 0 (in `capacity.csv` the `State` and `Note` columns say why). The Spend files hold credits and capacity units only: no price is read.

### Only sometimes

| File | When |
|---|---|
| `partial\` (`api-log.csv`, `findings-partial.json`, `INCOMPLETE.txt`) | After Ctrl+C or an error that stops a run that already has findings. The results are incomplete: do not use them for a decision. There is no resume. |
| `PPCS-error.log` | After an error that is not a mistake in an input: the error and its call stack, in the output folder when the run already had findings and `-Redact` is off, otherwise in the current folder. |
| The redaction map (`-RedactionMapPath`) | Only with `-Redact`, in the file you name **outside** the output folder. It holds the real names: keep it private. |

## Reading the report

The [sample report](docs/sample-report/README.md) shows what the report looks like: it is made from a made-up tenant ("Contoso Energy") and generated by `tools\New-SampleReport.ps1`. Open the [interactive sample report](https://russrimm.github.io/PowerPlatformGOVerview/sample-report/report.html) in your browser (GitHub itself shows HTML files as source, so on github.com download `docs/sample-report/report.html` instead). [Which page answers which question, by role](docs/reading-guide.md), and every term in the [glossary](docs/glossary.md).

The report shows one section at a time. The navigation bar at the top is the table of contents, in five groups: **Brief** (Summary, Since last run with `-BaselinePath`), **Plan** (Start here, Roadmap, Accepted risks with `-ExceptionsPath`), **Explore** (Scorecard, Estate, Environments, Agents, Data policies, People and access, Spend and capacity, Usage), **Evidence** (All findings, Manual checks) and **Method** (Appendix, which also holds the glossary "Terms and numbers"). A page that has nothing to show for your tenant is left out. Select a group to see its pages, and a page to open it as its own page; the Executive overview and, when it was written, the Tenant drift page are linked on the right under Related documents. Use the **Next topic** button at the lower right of each page (and **Previous topic** at the lower left) to step through the sections in the same order. The last page has no Next button. On a narrow screen the groups sit behind a **Menu** button.

- **The header.** The top of the report, the executive overview and the drift report names the customer (with `-CustomerName`) and shows one line: when the run started, who prepared it, the script version and the tenant. A tenant ID (a GUID) is shortened to its first eight characters, with the full ID in the tooltip and on the printed cover. The confidential notice sits beside it (a Confidential badge on a narrow screen). A run made with `-Redact` shows a red **Redacted** badge and a shorter notice instead: names, accounts, IDs and URLs are pseudonyms, counts and scores are unchanged, and redaction is best effort, so review the files before you share them.
- **Links and bookmarks.** The address shows the open section (for example `report.html#scorecard`), so you can bookmark or share a section, reload the page, and use the browser's Back and Forward buttons to move between sections. A link to a finding (`#f-F012`) or to an area in All findings (`#area-4`) opens the right section first and then scrolls to the item, so the links in Start here, Roadmap, the Scorecard and the executive overview work as before. **Copy link** on a finding copies its address when the browser allows clipboard access. If copying fails, it opens the finding and tells you to copy the link from the address bar; when the clipboard API is absent, it behaves as a normal finding link.
- **Copy as ticket.** Every finding, and each of the five fixes under **What do I do** on the Summary, has a **Copy as ticket** button. It copies plain text to paste into a work item, an email or a chat: the finding ID and title, the severity and status, the area, the first sentence of why it matters, the recommended action, the suggested owner and effort, and a link back to the finding. The text is built in your browser from what is already on the page and is never sent anywhere. The button says Copied for a moment; if the browser refuses to copy, the text is shown selected so you can copy it by hand. To hand over many fixes at once, use the work item files (see [Owner routing and hand-off](#owner-routing-and-hand-off)).
- **Search and find in page.** Ctrl+F searches every page in Edge and Chrome: the pages you are not looking at are hidden only until a match is found, and the browser then shows the page that holds it. A browser that does not support this searches only the page that is open, so use the search box. The status, severity, owner and area filters and the search box (which also looks inside the evidence tables) are on the All findings page, which holds every finding, and Expand all and Collapse all work there too. Press `/` to go to the search box of the page you are on (unless you are typing) and Esc to clear it.
- **Printing.** With JavaScript the header has two buttons. **Print this page** prints the page you are on, with every row of its tables. **Print everything** prints every page in navigation order, with the header as the cover, each topic on its own sheet, the rows each page shows on screen and, under a table that continues on screen, a note that says how many rows the report on screen holds. Without JavaScript, or with the browser's own Print command (Ctrl+P), the report prints everything. The print layout is black on white, leaves out the navigation, buttons, filters and decoration and keeps the content, repeats table headers, does not split a row, card or ledger line, shows the page number in the margin and starts every topic with a line that names GOVerview, the customer, the short tenant ID, the run, the script version and Confidential (or Redacted for sharing). A whole report is long: the sample report in this repository (179 findings, 645 assets) prints about 112 Letter pages or 108 A4 pages with **Print everything**, and the length varies with the tenant. For leaders, print `executive-overview.html` instead. It prints on one page when it lists six urgent or high-risk fixes or fewer and on two pages when it lists more (it lists at most ten and says `Showing 10 of 43 urgent or high-risk fixes; the full list is in the roadmap of the full report`); the sample's overview is two pages on Letter and on A4. The drift report prints compactly, the first 15 rows of a long table with a line such as `Showing the first 15 of 107 changes`; the sample's drift report is six pages on Letter and on A4. Those two documents have one **Print** button.
- **Without JavaScript** the report shows all sections one below the other, as in earlier versions, and the navigation links jump to each section. The buttons that need JavaScript (Print this page, Print everything, Copy link, Copy as ticket and the Scorecard sort control) are not shown.
- **Keyboard and screen readers.** The links and buttons can be reached with Tab and used with Enter, and one 3 px focus ring shows where you are on every page. The open section's link is marked as the current page, a new section is announced and its heading takes focus, the filter chips are toggle buttons that say whether they are pressed, counts such as "Showing 12 of 122" are announced when they change, and a copy says Copied (or Copy failed) and announces it. The report follows forced colors (the Windows high-contrast themes) and `prefers-contrast: more`, and the smooth scrolling is turned off when the system asks for reduced motion.
- **Wide tables.** A table that is wider than its box scrolls sideways inside the box, as a region that Tab can reach and that says it scrolls sideways, instead of widening the whole page. The table then loses its sticky header, which needs a box that does not clip.
- **The Scorecard** is one ranked list with a row for each of the 18 areas, lowest score first and an area with no score last. A row shows the area's place on the shared 0 to 100 scale, its score and band (or that a Critical gap holds it at Developing), how many checks fail, are partly met, pass, could not be verified or are context only (and how many are accepted risks), its **biggest gap** (the first open item of Fix these first, linked to its finding) and the suggested owner. Under the list, the score of each section (not an average of its areas). With JavaScript, **Sort by** orders the rows by score, name or area order and announces the order; without it the rows read in rank order. An area with no score has a solid muted bar that says Not scored.
- **Executive overview and tenant drift** are documents of their own. Each opens with the Summary's verdict band, the run date and a map of the three documents (Full report, Executive overview, Tenant drift, with the one you are reading marked **This page**), scrolls as one page and has a print layout of its own. See [Executive overview](#executive-overview) and [Tenant configuration drift](#tenant-configuration-drift).

The findings list can be filtered by status, severity, suggested owner and area, searched, and expanded or collapsed. There is a light and a dark theme, which follow the system setting.

The About dialog (and the card at the bottom of the page) also suggests a next step: contact your Microsoft Customer Success Account Manager (CSAM) to schedule a review of the findings with a Microsoft Cloud Solution Architect (CSA). The script is still an unsupported personal project; the review is a conversation about your findings, not support for the script.

### The Summary

The first page of `report.html` answers three questions in order: how are we doing, what do I do first and who does it. It is built from the same results as every other page, and each part links to the page that holds the evidence. From the top:

- **The verdict.** One sentence, for example `Critical risk: 8 urgent fixes cannot wait, 3 of them are quick wins.` It names the overall risk level (Critical, High, Moderate or Low, set by the worst open gap) and counts the fixes that come first. When fewer than 10 checks returned a result, or the run is NOT RELIABLE or FAILED, it says `Not rated:` and why, because a risk level over nothing would mislead. Beside it is the **maturity** scale (At risk, Developing, Established, Leading) with the score, the change since the last run (for example `+4 points since 2026-11-14`, from the drift history or from `-BaselinePath`; when there is nothing to compare, the page says why, for example `-SkipDrift`) and how many accepted risks were left out of the score. Overall risk and maturity are two different instruments: the risk level is set by the worst open gap, and maturity is the share of tested controls that are fully met.
- **The run outcome note.** When the run is not OK, a note under the verdict says how far to trust it: **Incomplete** (too few checks returned a result, 25% or more could not be verified, Critical or High checks could not be verified, or a scan limit cut a step short; the verdict stays and is a lower bound), **Not reliable** (the inventory was empty or refused; the maturity is for reference only) or **Failed** (most calls failed; no score is shown). They are the words of the console RESULT block, and the note replaces the old Provisional wording. A scan limit that cut a step short is also named right after the verdict.
- **Three columns.** *How are we doing*: the urgent fixes (Critical-severity gaps, failing and partly met), the high-risk fixes, the controls in place out of the tested controls and the findings the review could not check. *What do I do*: the five fixes that come first, each with its recommended action, suggested owner and effort and a **Copy as ticket** button. *Who does it*: the urgent and high-risk fixes by the role best placed to make them, and how much work they are (quick wins, policy or process changes, projects).
- **Start with your question.** One door for each reader (CIO and leadership, Security, Platform admin and CoE, Compliance and audit, Cost and licensing and, under More, Service desk and Architect), with the question that reader brings and up to five links to the pages that answer it. A door links only to pages this run has. The same doors are in the [reading guide by role](docs/reading-guide.md).
- **Dates that matter.** Dated Microsoft changes that hit the environments the review read (unmanaged developer environments, Dataverse for Teams and the retirement of the inventory data export preview), in the next 180 days and the last 30. Each shows what it hits, how many of your own environments it hits (or that the review could not tell, when the inventory was not read), the Microsoft Learn page it comes from and the day it was checked against that page; the expiry of each accepted risk in the exceptions file is listed too. Days are counted from the run date, never from the clock, so a report reads the same when it is opened later. Microsoft dates can move: confirm a date on the linked page before you plan around it. Every date, including later ones, is in `important-dates.csv`.
- **Decisions for you.** Optional settings that Microsoft documents and each customer decides on (Managed Environments, sharing limits, the IP firewall, Copilot policies and more), each shown as **adopted**, **not adopted**, **to review** or **not read**, with what the review read, the suggested owner and effort and the finding behind it. The first six are on the page and **Show all** opens the rest; the full list is in `decisions.csv`. They are information only: none is a gap, and none changes the score or the fix lists.
- **Key numbers.** Up to six headline numbers in three groups (Estate, Exposure, Capacity and usage). Each says what it is out of (for example `of 34 published agents`), carries a state word only where a rule judges it (Needs action, Watch or OK; No rule for an optional feature, which is never a gap) and opens a short *What this counts*. A state is judged against the size of the group a number is counted in, so 1 of 5,000 and 8 of 50 do not look the same. **All numbers** lists every number of the run, and one that was not read says Not read with the reason. See [Governance KPIs](#governance-kpis).
- **What is working, What we could not see, Scope and confidence.** Three folds near the bottom: the areas that are Established or Leading and the most important controls that pass; the Not verified findings grouped by what blocks them, with the one thing to do about each; and how complete the picture is (the share of checklist items covered by automation, the share of API calls that succeeded and the confidence mix) with the limitations to keep in mind.
- **Terms and numbers.** The Appendix defines every number (what it counts, what it is out of, how its state word is decided and its name in `run-summary.json`) and every term, so no word on the page needs a search. The terms are in the [glossary](docs/glossary.md) too.

The Word report and the deck say the same things: the same verdict, run outcome note, change since the last run, dates (with Microsoft Learn links only) and decisions. The summary section is still titled Executive summary there, and Dates that matter and Decisions for you follow it.

### What the new pages answer

Version 2.3.0 adds three pages to the Explore group (Estate, People and access, Spend and capacity), adds more to the Agents and Environments pages and gives the Summary its dates and decisions. Each page starts with the question it answers, gives its headline numbers with their basis and says what it could not read. They are **informational**: they add no finding and change no score, Fix these first, roadmap or exit code. A source that could not be read says Not read, never 0, a count that is only a floor carries a plus sign, a table that shows only part of its rows says `Showing N of M` and names the file that holds the rest (in the Word report and the deck too, for example `Showing the first 25 of 30 environments`), and a page is left out when nothing could be read for it. A count of one is written in the singular (`1 account holds`, `1 is beyond the scan limit`). See the [reading guide by role](docs/reading-guide.md).

| Page | The question it answers | Files |
|---|---|---|
| **Estate** | What do we have, who builds it and what does it connect to? The makers and what each owns, every app, flow, agent and site, and the connectors in use with how the data policies classify them. | `makers.csv`, `asset-register.csv`, `connector-usage.csv` |
| **People and access** | Who can administer or change production: directly, through a team, as a standing or PIM eligible Microsoft Entra role, as an application, or through a tenant-wide Power Platform role-based access control role? | `privileged-access.csv` |
| **Spend and capacity** | Are we about to run out of capacity or credits, where does the consumption come from and which Copilot seats are idle? Credits and capacity units only: the script reads no prices, so there is no currency. | `capacity.csv`, `credit-consumption.csv`, `environment-entitlements.csv`, `licenses.csv`, `billing-policies.csv` |
| **Agents** (more detail) | How is each agent built and shared: where it was created, its harness, orchestration and model, whether it reports an Entra Agent ID, who made it and who can edit and use it? | New columns at the end of `agent-risk-register.csv` |
| **Environments** (more detail) | What does each environment hold and audit, who made it and how is it kept? | New columns at the end of `environment-profile.csv` |
| **Summary: dates that matter, decisions for you** | Which dated changes affect the environments we read, and which optional decisions are the customer's to make? The decisions stay information: they are never a gap. | `important-dates.csv`, `decisions.csv` |

#### Estate: assets, makers and connectors

`report.html#estate`. It counts what the run already downloaded (apps, flows, agents and Power Pages sites, the connector catalog, the owner lookup and the usage lists) and makes no call of its own. It adds one key number, **Makers**.

- **The numbers.** Environments (by type), makers (owner accounts of at least one asset, and how many assets report no owner), assets (apps, flows, agents and Power Pages sites) and connectors in use (standard, premium, custom and deprecated), each with its basis and a short *What this counts*.
- **Makers.** Everyone who owns at least one app, flow, agent or Power Pages site, most assets first: the status of the account (Active, Disabled, Deleted, Guest, Application, Unknown or Not read) from the Microsoft Graph owner lookup, what they own by type, the environments and the last change.
- **Assets.** Every app, flow, agent and Power Pages site with its owner, created and last change dates (for an agent, the last published date, because the agent inventory has no modified date), who it is shared with (agents and apps), its connectors and its flags: No owner reported, Owner deleted or disabled, Quarantined, Not modified for N days, Not published for N days, Never published and Not used. An asset without a flag is not proven to be in use or healthy. The page lists the first 500 assets, those with the most flags first, and shows 100 at a time with search; `asset-register.csv` has every asset.
- **Connectors.** Every connector that at least one app, flow or agent lists, most assets first: the tier from the connector catalog (Premium is a connector tier, not a statement about who needs which license), the publisher, how many assets, owners and environments use it, and the data policy class, which is what your data policies do with it in the environments where assets use it (Business, Non-business, Blocked, Varies, No policy or Not read), with Deprecated and Preview marks. A connector that is not in the catalog is counted as custom. When the catalog could not be read, no connector is called custom, and with `-Redact` every connector shows as a pseudonym (the ID of a custom connector holds the name its maker chose, and without the catalog it cannot be told from a Microsoft connector); the **Connector catalog** line under *What this page read* says so.
- **Not read, never 0.** A value the inventory does not return says Not read. An owner the lookup did not cover is Unknown, and with no owner lookup (`-SkipEntra`, `-AuthMethod Token` or a refused lookup) every owner is Not read.
- **What it cannot see.** A built-in action is not a connector (a flow that calls an outside service with the HTTP action shows no connector for that call). A connector used as a data source is listed, but it reports no operations. Code apps, App Builder apps and Power Pages sites do not report connectors, and model-driven apps rarely do (the inventory records a connector on the canvas page embedded in a model-driven app, not on the app), so the Connectors cell of such an asset says Not read unless the inventory returned a list for it; an empty list is 0. The inventory lists the connectors an asset is built with, not its connections, so it cannot say whose credentials a connection uses. A maker is an owner account: a person with two accounts counts twice, and a person who built an asset that someone else now owns is not counted.

#### People and access

`report.html#people`. It reads only what the Entra, Power Platform role-based access control and Dataverse checks already read (2.1, 2.2, 3.3, 5.4, 6.1, 6.2 and 6.5), so it makes no call of its own. It needs no permission of its own either; the Power Platform role assignments that check 2.1 reads need the permissions in [Access required](#access-required), and without them the page says Not read for them.

- **Who counts.** **Privileged** means a role that lets someone administer (Global, Power Platform and Dynamics 365 Administrator in Microsoft Entra; Owner, Contributor and RBAC Administrator of Power Platform role-based access control, preview, when held for the whole tenant; System Administrator and System Customizer in Dataverse) or build (Environment Maker). The register also lists who can read conversation transcripts (Bot Transcript Viewer); they are not counted as privileged people. A person who holds several roles in several places counts once.
- **The numbers.** In two groups: *Who holds privileged access* (people with privileged access, and how many hold it tenant-wide, in environments and in both; guests with a privileged role; application users with an admin or build role) and *How and where it is held* (environments with more than 5 System Administrators, teams and groups with an admin or build role, and standing Entra admin assignments with how many accounts are PIM eligible).
- **People with the most access.** People, applications and groups that hold access in more than one place, most places first (a note says how many are shown, of how many). The tenant counts as one place and each environment as another.
- **Tenant-wide Entra admin roles.** For each role, the standing people, the standing groups and applications, and the accounts that are PIM eligible and have to activate the role first.
- **Power Platform roles for the whole tenant.** Power Platform role-based access control (preview) lets an administrator give Owner, Contributor, Reader or RBAC Administrator to a user, a group or an application at the tenant, environment group or environment scope, and an assignment at the tenant scope is inherited by every environment group and environment. Finding 2.1 reads the assignments and the register lists each principal that holds Owner, Contributor or RBAC Administrator at the tenant scope (**Direct**, check 2.1). A group is one row and its members are not read. An assignment that comes from an Entra or Dataverse role, one at a narrower scope, one that has expired and the read-only Reader role are in the evidence of the finding and not counted. Finding 2.1 rates more than 5 principals a Warning and a group Info with a recommended action; see [docs/checks.md](docs/checks.md#2-tenant-settings-and-admin-access).
- **Who holds what.** One row for each person, application or team, place, role and way it is held (**Direct**, **Via team**, shown once with the first team, or **PIM eligible**), with the check that read it as a link to the finding. Filters for the kind, the place (tenant-wide, production and default, other environments) and the way, and a search box, need JavaScript; without it the register reads as one table. The page holds the first 2,000 rows and shows 100 at a time, and `privileged-access.csv` has every row.
- **Environments by System Administrators.** The count finding 6.1 made for each environment, and how many others hold an admin or build role there (other roles, teams and groups, application users and guests). A number is shown only when the step that fills that column read the environment: an environment that refused the read, or that the Dataverse scan limit left out, says **Not read** in that column, never 0. Guests come from two steps (the System Administrators and the maker roles), so when only one of them read the environment the number is a floor, such as `0+`.
- **Not read, never 0.** A step that was skipped or refused, an environment that refused the read, a team list that was cut, and an Entra role, the PIM read or the Power Platform role assignments that were refused each say so under *What this page read*. A count that is only a floor carries a plus sign (for example `12+`), and where nothing was read the number says Not read.
- **Names it does not have.** The PIM eligibility read returns account IDs without names. An account that is only PIM eligible is named from a standing assignment or from the owner lookup when either knows it; otherwise the page shows one row for each role (`3 accounts (names not read)`) and leaves the accounts out of the people count, and the file lists every account ID. People who hold Bot Contributor or Bot Author directly are counted by check 9.8 but not named, so they are not on this page (the teams, groups and applications that hold those roles are).
- **What it does not cover.** Power Platform role-based access control assignments at an environment group or environment scope (Microsoft documents a preview search that returns them; this review reads the tenant scope only), custom Dataverse roles (Microsoft publishes no list of the privileges that make a role administer or build), Entra roles other than the three above, Azure roles (Azure, not Power Platform), who owns a site or a Teams team, and who an individual app, flow or agent is shared with. The reason for each is under [What it does not check](#what-it-does-not-check).
- **Personal data.** The page and the file name people and their accounts, so treat them like the rest of the folder; `-Redact` replaces the names.

#### Spend and capacity

`report.html#spend`. It adds up and explains what the capacity, credit, license and policy checks already download, including the seat activity (18.9) and the credits by funding class (15.2). It shows credits and capacity units only, never a price: the Copilot Cost Management API says it returns no currency, invoice, price or settlement amounts, so money is in your agreement, in Azure Cost Management (pay-as-you-go is billed in Azure) and in the billing pages of the Microsoft 365 admin center. It adds two optional reads of its own (see [Access required](#access-required)).

- **Seven numbers, in three groups.** *Capacity*: the highest Dataverse storage use (database, file or log), with used of total and what is over. *Credits*: environments in overage and the Copilot Credits consumed in the window, billed and not billed. *Seats and billing*: Microsoft 365 Copilot seats assigned out of purchased, **Copilot seats idle** (assigned seats with no activity in the last 28 days, at least; the period is `-SeatActivityDays`), pay-as-you-go billing policies and environments on pay-as-you-go. Each has its basis, a state word where a rule judges it and a short *What this counts*; the capacity, overage, seat and idle seat numbers are the same figures as findings 15.3, 15.2 and 18.9. An idle seat is a cost to reclaim, not a security gap.
- **Sections.** **Capacity** (every capacity type with used, total, over, the service's own status and where each total comes from, and the storage the service says could be reclaimed). **Credits** (consumption in the window by environment, product and feature, and by channel, model and resource type; the credit balance by billing method; the credits used last month by funding class; and the spending policies with their audience, billing, limits, whether they select Cowork, groups and alerts). **Allocations by environment** (each environment's Copilot credit allocation, consumption, status, tenant pool and pay-as-you-go use, and the non-production environments that draw on the tenant pool with no allocation). **Licenses** (every license SKU with purchased, assigned and not assigned seats and, when read, the trial flag and the next change, and a **Seats assigned vs active** table from the Microsoft 365 Copilot usage report: seats assigned, people in the report, people with and without activity in the period, and the assigned seats with no activity, at least). **Billing policies** (each pay-as-you-go policy and the environments linked to it). **What this page read** (each source, its host, the access it needs and whether it was read).
- **Credits by funding class.** The Cost Management funding report splits the credits of the last complete UTC month into prepaid, pay-as-you-go, unbilled overage and non-billable, with each class's share. Overage is use above the purchased pool and is not an invoiced charge. A class the service did not return is not shown and is not zero, and a month with no rows says so instead of showing 0.
- **Idle seats are a lower bound.** The usage report lists everyone who held a Microsoft 365 Copilot license in the past 180 days, so it can include people who no longer hold a seat. The review therefore reports the assigned seats minus the people who were active (the seats that cannot be matched with an active person) as "at least", with a plus sign. It also shows the people with no activity separately, and how many of them have no activity on record at all. When your tenant conceals user names in reports, the page and the finding give counts only and say that the report privacy setting conceals names.
- **Billed and not billed.** Billed credits are activity that deducted credits and not billed credits are activity that did not (Microsoft Learn). The agent Monitor page in Copilot Studio shows billed credits only, so it can show less than this page.
- **The window and the route.** The usage report covers complete UTC days and keeps 30 days, so the window ends yesterday. When the older entitlement insight call answered instead of the Copilot Credit usage report, the page says which route the numbers came from.
- **Over capacity, with one rule.** The service decides whether a capacity type is covered by unused capacity of another type, so a type can be above its own total without being an overage. The page shows the service's status next to the raw numbers and rates each type with one rule: **Needs action** when it is above its entitlement and not reported as covered, **Watch** from 85 percent of its entitlement or when it is above it but reported as covered, and **OK** below. The Summary rates its **Dataverse capacity** key number with the same rule (the worst state of all capacity types, and it names another type that needs action), so the two cannot disagree. When no Database, File or Log type returned both a total and a use, there is no percentage: the key `Highest Dataverse capacity use %` is absent from `run-summary.json` and the Summary says **Not read** with the reason, never 0 percent and OK. A capacity size is written the same way in the page, Word and the deck, and a size above zero that rounds to nothing reads `<0.01 GB`, never 0.
- **Not read, never 0.** A refused, empty or malformed answer is Not read, with the reason and the next step. Two things are not read at all: the storage use of single environments (capacity is read for the whole tenant), and how much of each spending policy's limit has been used (no usage report is split by spending policy, and the credit balance is for the whole tenant by billing method or for one named user, so a figure would be an estimate and none is shown; the page lists the limits and alerts of each policy). Whether an assigned Copilot seat is used is read from the usage report, and says Not read when that report is skipped (`-SkipSeatActivity`), refused (it needs `Reports.Read.All` and a Microsoft Entra role that can read usage reports) or not in the documented shape. A price is never read.

#### Agents and Environments: more detail

- **Agents.** Under the risk register the page adds **How each agent is built and shared**: where each agent was created, its harness, orchestration (for example Generative or Classic) and model, whether it reports an Entra Agent ID, who created it, how many users and groups can edit it and use it (or Entire tenant), and the totals of tool operations and connectors the inventory reports. The register lists up to the 100 highest-risk agents and, when there are more, says `Showing the 100 highest of N agents`; `agent-risk-register.csv` has every agent. An **Agents by model** note counts the agents by model and says how many of them report an Entra Agent ID (`6 of 50 agents report an Entra Agent ID`). The field is in preview, so an agent whose record does not return it says **Not reported**, never No: it is not counted as one without an ID, and it may still have one. Several of the other fields are in preview too: a field the inventory does not return says Not reported and is never worked out from another field, and the page says when the inventory returned no value for a field for any agent. The risk score does not use any of them. **Agents with their own Microsoft Entra identity** is a new key number (`Agents with an Entra Agent ID` in `run-summary.json`; it counts the agents that report one).
- **Environments.** The page has three registers instead of one wide table. The risk register shows the environment, its type, whether it is managed, its security group, the System Administrator count, the rating, the risk score and the flags. **What each environment holds and audits** has apps, flows, agents and sites in separate columns, conversation audit, Dataverse audit and the Copilot credits allocated. **Who created each environment and how it is kept** has the creator, the created and last modified dates, the description, the release channel, key management, the earliest backup and the security group name. **Related** links each environment to its row on the Data policies page and to up to three open findings (Fail or Warning) whose evidence names it, one link for each check. Each value comes from an environment read the review already made, and a value no read returned says Not read; none is filled in from another field. The security group name is shown only when a Dataverse team of that group was read in the environment, because the review makes no directory call for it. Findings are matched to an environment by its name, so two environments with the same name show the same findings.

### The Data policies page

The **Data policies** page (`report.html#policies`, in the Explore group) answers three questions: which data policies and advanced connector policies exist, where is each one assigned, and what does each one set.

- **Two different controls, shown side by side.** A **data policy** (also called a DLP policy) sorts connectors into **Business**, **Non-business** and **Blocked**; connectors in the Business and Non-business groups cannot be used together in the same app, flow or agent, and a connector the policy does not list goes to its **default group**. An **advanced connector policy (ACP)** is a newer, separate control from Microsoft Learn: a strict allowlist, so every connector or action that is not allowed is blocked, including new ones. ACPs have no Business or Non-business groups and are assigned to environments or environment groups, not to the whole tenant. In this repository "ACP" always means advanced connector policy (check 4.5 refers to it).
- **What the page shows.** A summary strip (counts of policies, tenant-wide and environment-scoped policies, environments covered and with no policy, connectors blocked or in each group) and plain-language call-outs such as "N environments have no data policy or ACP" or "policy X applies to all environments except Y". Then **every policy** as an expandable card with its scope, where it is assigned, its settings (default group, connector counts per group, custom connector URL patterns, connector endpoint rules and action rules, who created and last changed it, and for an ACP the allowed connectors and any action limits). Then **every environment** with the policies that apply to it, a **policy set** view that combines the environments that get exactly the same policies, an **environment by policy matrix**, and a **connector by policy matrix** that flags connectors the policies treat differently.
- **Interactive.** Search and filter the policies by type and scope, expand or collapse all, pick an environment to see everything that applies to it, filter environments by type or to those with no policy, search and filter connectors by classification, compare up to three policies side by side with an option to show only the differences, sort any table, and copy or download the table you are looking at as CSV (built in the page; cells that would start a formula are neutralized the same way as the CSV files). A link such as `report.html#pol-2`, `#acp-1`, `#polenv-5` or `#pset-3` opens that policy, environment or policy set, and the policy labels and environment names in the matrices are links. Tables show the first 100 rows with a visible "Showing N of M" count and a button to show all of them; nothing is dropped silently.
- **Without JavaScript** every card is open and every table is plain HTML with every row, so the page reads as a long document. With JavaScript, printing opens every card, **Print this page** also prints every row of the tables, and **Print everything** (or Ctrl+P) prints the rows the page shows. The page works offline from a file, carries no external resources and keeps the report's Content-Security-Policy (its script is part of the report's one script, covered by the same hash).
- **How "applies to" is worked out.** A data policy applies to an environment when its scope says so: all environments, all environments except a list that does not name it, or a list that names it (a single-environment policy is a list of one). An ACP applies to the environments of the environment group it is assigned to, or to the environment it is assigned to directly; a rule published on an environment group takes precedence over the same setting on the environment (Microsoft Learn: [Advanced connector policies](https://learn.microsoft.com/en-us/power-platform/admin/advanced-connector-policies)). When several policies apply to an environment the page shows the combined effect as Microsoft Learn documents it ([Combined effect of multiple data policies](https://learn.microsoft.com/en-us/power-platform/admin/dlp-combined-effect-multiple-policies)): a connector that any applicable policy blocks is blocked, an allow in one control never overrides a block in another, and connectors that are Business in one policy and Non-business in another are grouped per policy. An ACP also blocks a catalog connector it does not allow (default-deny). Where an environment has both kinds of policy, Learn calls this mixed mode: the most restrictive result applies.
- **What it cannot tell you.** ACP-only mode (the "Advanced connector policies only" rule, which makes data policies stop applying in that scope) is not read: Learn does not document how it appears in the API, so the page says where an ACP applies and asks you to confirm the mode in the Power Platform admin center. Connector endpoint rules, action rules and custom connector URL patterns are shown only when the policy data the API returns includes them; otherwise the card says they were not returned (never that there are none). Policies the signed-in account cannot see are not listed. An environment is never called "No policy" when the data policies or the ACP assignments could not be read; it is called "Not determined" and a call-out says why.
- **Files.** `data-policies.csv`, `data-policy-connectors.csv`, `data-policy-rules.csv`, `data-policy-assignments.csv`, `environment-effective-policies.csv` and `data-policy-effective-connectors.csv` hold the same data (see [Output files](#output-files)), whatever `-Format` says.

### Choosing the report formats

One run writes all three report documents by default. Use `-Format` to write only the ones you need (the values are not case-sensitive, and tab completion lists them):

| Command | Report documents written |
|---|---|
| `.\Invoke-PPCSReview.ps1` or `-Format All` | `report.html` with `executive-overview.html` (and `drift-report.html` when earlier runs are found), `report.docx` and `report.pptx` |
| `-Format Html` | `report.html`, `executive-overview.html` and, when earlier runs are found, `drift-report.html` |
| `-Format Docx` | `report.docx` only |
| `-Format Pptx` | `report.pptx` only |
| `-Format Html,Docx`, `-Format Docx,Pptx` and so on | The documents you name |

- **The data files do not change.** `findings.csv`, `findings.json`, `findings-register.csv`, `run-summary.json`, `api-log.csv`, `checklist-coverage.csv`, the usage and evidence CSV files, the risk registers, the hand-off files and the drift CSV files (`drift-history.csv`, `drift-changes.csv`) are written whatever `-Format` says, and they hold the same content.
- **`executive-overview.html` and `drift-report.html` belong to `Html`.** They are written whenever HTML is, and not otherwise. The Word report and the deck have their own summary of the drift when earlier runs are found.
- **`-OpenReport`** opens `report.html` (with the executive overview and drift report) when HTML was written, otherwise `report.docx`, otherwise `report.pptx`.
- **`-Redact`** applies to every document, their properties included (see [Sharing a report safely](#sharing-a-report-safely)).
- **A document that cannot be written does not stop the run.** The script prints a warning, lists the reason under Limitations (in `run-summary.json` and in the other documents), leaves the file out and writes everything else.
- **A wrong value is refused before the script signs in,** with the list of allowed values. A comma-separated list (`-Format Html,Docx`) also works when you start the script with `pwsh -File`.

### The Word report and the PowerPoint deck

Both files are written from the same results as `report.html` (the same findings, scores, roadmap and wording), so the numbers always match. Neither needs Office on the machine that runs the script.

**`report.docx`** follows the order of the HTML report: a cover (title, customer, tenant, prepared by, run date, script version, and the headline result), a contents list, then **Executive summary**, **Dates that matter**, **Decisions for you**, **Since the last run** (with `-BaselinePath`), **Tenant configuration drift** (when earlier runs are found), **Start here**, **Roadmap**, **Accepted risks** (with `-ExceptionsPath`), **Scorecard**, **Estate**, **Environment profile**, **Agent risk register**, **People and access**, **Data policies and advanced connector policies**, **Spend and capacity**, **Usage and adoption**, **All findings**, **Manual checks** and the **Appendix** (which holds **Terms and numbers**). A page that has nothing to show for your tenant is left out of the document too. In All findings each area has its own heading; every finding that needs action shows its status and severity, what was found, the recommended action, why it matters, the suggested owner and effort, an evidence table (the first 10 rows and at most six columns, with the Owner column kept; the full list is in `evidence\*.csv`), the control details and the Microsoft Learn links as real hyperlinks. Passing and informational findings are listed in a short table.

- Real Word styles (Title, Heading 1 to 3, table styles), a header and footer with the report title and page numbers, tables whose header row repeats on each page and whose rows do not split, and document properties (title, subject, author, language en-US).
- Status and severity cells are colored and always carry the text too, so nothing depends on color alone. The colors meet the 4.5:1 contrast ratio.
- The contents list is a real Word table-of-contents field that is already filled in, so it works the moment the file opens. It has linked entries but no page numbers; right-click it in Word and choose **Update Field** to add them.

**`report.pptx`** is a 16:9 deck with a consistent theme: a title slide, the agenda, **Executive summary** (a score gauge, the risk level and the Critical and High gaps), **Dates that matter**, **Decisions for you**, **Findings at a glance** (a status bar and the severity matrix), **What to fix first**, the **30/60/90-day roadmap**, **Start here**, the **Scorecard by area** (one bar per area), **Since the last run** and **Tenant configuration drift** (when they apply), **Accepted risks** (with `-ExceptionsPath`), **Estate**, the **Environment profile**, the **Agent risk register**, **People and access**, the **Data policies** slides (the summary with the coverage bar, the policies and where they apply, and the policy sets and their combined effect; at most four slides), **Spend and capacity** (two slides), **Usage and adoption**, the top **Critical and high findings** (paged, six to a slide, at most 18), the **manual review items**, **How complete is this picture**, **Next steps** and two appendix slides. A page that has nothing to show for your tenant has no slide.

- Every slide has a title, the report title in the footer, a slide number, and short speaker notes in plain, casual language with the real numbers.
- Charts are drawn from the real data with shapes (grouped, with alt text), and tables are real tables with a header row. Long text is shortened with an ellipsis on the slides only, and long lists are split across slides, so nothing runs off a slide; the full text is in the Word report and the HTML report.

**How they are built and what they contain.** An Office file is a ZIP archive of XML parts, so the script writes them itself with the .NET compression classes: no Office, COM automation, PowerShell module, Node or Python, and no download. Every name or description from the tenant is cleaned (control characters and lone surrogates removed) and escaped before it goes into the XML, every part is checked to be well-formed before the file is written, and the file is written to a temporary name and moved into place, so a failure never leaves a broken file. The files hold no macros, embedded objects, images, external templates or links to files; the only fields are the contents list and the page numbers, and the only hyperlinks are `https` addresses on Microsoft Learn (and the related tool named in the appendix). `tools\Test-OfficeReports.ps1` checks all of this, and the files were also opened in Microsoft Word and PowerPoint to confirm they open without a repair prompt. They are standard Office Open XML, so other viewers should open them, but only Word and PowerPoint were tested.

### Results

| Result | Framework term | Meaning |
|---|---|---|
| Fail | Gap (0) | The control is absent or ineffective. |
| Warning | Partial (1) | The control exists but is inconsistent, incomplete or only partly evidenced. |
| Pass | Meets (2) | The automated test passed. It is not proof that the whole checklist item is satisfied. |
| Info | Not scored | Context, inventory, or an optional recommendation. It does not change the score. |
| Not verified | Not verified | The data could not be read (permissions, a preview endpoint, or the tenant lacks the feature). Treat it as unknown, never as a pass. The CSV and JSON files call this status `Unavailable`. |
| Accepted risk | Not scored | A Fail or Warning the customer accepted in the exceptions file. Left out of the score, Fix these first and the roadmap. The CSV and JSON files call this status `Accepted` and keep the original result in `AcceptedFrom`. See [Accepting a risk](#accepting-a-risk). |
| Manual | Not automated | A framework item the script cannot test. Review it by hand. |

### Severity, confidence and scoring

- **Severity** (Critical, High, Medium, Low) is the checklist's default priority: how serious the item is if it is a gap. Adjust it for likelihood and impact in the customer's context. It is shown only on items that need action or verification.
- **Confidence** tells you how much to trust a result. **Configuration**: read directly from the service. **Sample**: covers only part of the tenant because of a scan cap or sampling. **Heuristic**: pattern-based detection such as secret scanning or write-like tool names, so verify before reporting. **Not verified**: could not be read.
- **Score** is points divided by twice the number of scored checks, where Pass is 2, Warning is 1 and Fail is 0. Info and Not verified are not scored. Bands: below 40 At risk, 40 to 69 Developing, 70 to 89 Established, 90 and above Leading.
- **Critical gaps** are Fail results with Critical severity. An area or the overall result is held at Developing while it has a Critical gap.
- **Not rated and Provisional.** Fewer than 10 scored checks means no band is shown (Not rated). If 25% or more of the checks could not be verified, or the inventory was empty, the rating is Provisional. The Summary shows both as a note beside the verdict (Incomplete, Not reliable or Failed, with the reasons; see [The Summary](#the-summary)), and `run-summary.json` has `Scores.Provisional`. Missing Microsoft 365 Copilot permissions add a few Not verified findings (one per data source); run with `-SkipM365Copilot` to leave those checks out instead of counting them as unverified.
- **Getting more coverage.** When findings are Not verified, the run ends with a short list of what blocked them, grouped by cause, the group that would add the most coverage first, with the one thing to do for each: for example `Microsoft Graph, permission denied (403): 9 findings. Needs directory read rights (for example Global Reader).` or `Power Platform API, permission denied (403), missing EnvironmentManagement.Environments.Read: 1 finding. The token lacks the delegated permission ...` with the steps to add that delegated permission. The console shows the cause, the number of findings and the first sentences of the action; the check IDs of each group are in the report and in `run-summary.json`. The same table is under **Appendix > Getting more coverage** (above Data collection health) in `report.html` and `report.docx`, and in `run-summary.json` as `CoverageGaps` (`Rank`, `Service`, `Cause`, `Findings`, `CheckIds`, `WhatToDo`; an empty list when every check could be verified). It uses only what the run already learned: the status and message of the refused calls and the existing hints, so it names a permission only when the service named it, and a finding that only says it could not be read takes the cause of the refused calls to its service. A check you skipped with a switch is its own group (`Skipped with -SkipLegacyApis`) that says which switch to leave out. Fixing the first group and running again is the quickest way to raise a Provisional rating. A scan limit that cut a step short (for example `-MaxDataverseEnvironments 10` on 84 environments) is listed in the same table as a group of its own (`Scan limit`: `Capped by -MaxDataverseEnvironments 10: Dataverse checks covered 10 of 84 environments`, the findings of those steps and the one parameter to change); the appendix also has a **Scan coverage** table, and the console prints the groups with a heading that counts both kinds. See [Scan limits and large tenants](#scan-limits-and-large-tenants).
- **Optional features are never gaps.** Features that each customer decides on (Managed Environments coverage and management of the default environment, environment routing, the admin digest, IP firewall, cookie binding, content security policy, session timeouts, sharing limits, solution checker enforcement, and the Microsoft 365 Copilot settings, Cowork access and self-service purchase) are reported as Pass when adopted or Info with a "Recommended" action when not. The one Microsoft 365 Copilot Warning is an enabled spending policy that can bill pay-as-you-go with no monthly limit.
- **Accepted risks are not scored.** A Fail or Warning the customer has accepted in an exceptions file leaves the score, Fix these first and the roadmap, and stays listed under Accepted risks with its reason, owner and expiry. See [Accepting a risk](#accepting-a-risk).

### Fix these first, roadmap and Start here

- **Fix these first** ranks every Fail and Warning (and Not verified items of High or Critical severity) by severity, then by Fail before Warning. Findings with the same root cause, such as orphaned assets, are shown once. The Summary shows the first five as **What do I do**, and `report.docx` lists the first eight under Fix these first.
- **Roadmap** places the same items: Critical goes to Contain, High to Standardize, Medium to Standardize (Fail) or Automate and measure (Warning), and Low to Automate and measure (Fail) or Optimize (Warning).
- **Start here** has 16 rows: the framework's 14 highest-value checks (admin roles and PIM; tenant data policy; default environment; Managed Environments and developer environments; unauthenticated agents; maker-provided credentials; sharing with Everyone; HTTP triggers and secrets; knowledge oversharing; write tools and autonomy; audit and detection; ownership and orphaned assets; transcripts; spend controls) and two usage-first rows (most-used assets; unused assets). The spend controls row rolls up every 15.2 finding, so the Microsoft 365 spending policy findings count in it too (the Warning for an enabled pay-as-you-go policy with no monthly limit turns the row to Warning).

### Owner routing and hand-off

Every finding names a **suggested owner** (the role best placed to fix it) and an **effort** level. Both come from a rules table in the script, so treat them as a starting point and adjust them for your organization.

| Suggested owner | Typical items |
|---|---|
| Power Platform admin | Tenant settings, data policies, environment groups, Managed Environment settings, capacity and credit controls, reassigning orphaned assets. |
| Microsoft 365 / AI admin | Microsoft 365 Copilot settings (web search, image generation, personalization, limited mode), Copilot Credits spending policies and Cowork access, the Microsoft 365 agent catalog, Copilot licenses and self-service purchase. |
| Entra / identity admin | Admin roles and PIM, Conditional Access, directory access for the owner lookup. |
| Security and compliance | Auditing, transcript retention, customer-managed keys, external connectors, MCP and skills. |
| Environment admin | Dataverse environment security settings, production roles, guest users, security groups, backups. |
| Maker or asset owner | The app, flow or agent itself: authentication, sharing, secrets, stale or unused assets. |
| Governance lead | Inventories, ownership and lifecycle process, usage reviews, privacy decisions. |

Effort is **Quick win** (a setting), **Policy or process change**, or **Project**. The owner and effort show on each finding card, under Fix these first and in the roadmap, and the findings list has an Owner filter. They are the last columns of `findings.csv` and `findings.json` (`OwnerRole`, `Effort`) and of `findings-register.csv` (`Suggested owner`, `Effort`, next to the blank `Owner / date`).

Three files hand the work over (skip them with `-SkipHandoff`):

- **`owner-outreach.csv`** has one row per asset owner, so an admin can notify makers. Each row gives the owner, contact (sign-in name when the owner lookup resolved it), owner status (Active, Disabled, or Not checked when `-SkipEntra` or the lookup failed), highest risk, counts of agents, apps and flows, the environments, the reasons, the assets (type, name, environment and reasons, up to 25 per owner) and a recommended action. It lists agents rated Medium or higher in the agent risk register, apps and flows with a deleted or disabled owner, assets with no owner, apps and flows not modified for `-StaleDays`, and agents never published (over 90 days old) or not published for `-StaleDays` (dormant is judged from dates only). Assets whose owner is unknown or whose account was deleted go in one row labeled `No owner`, because there is nobody to notify. Owners of disabled accounts get their own row with a reassign step first.
- **`workitems-azure-devops.csv`** and **`workitems-jira.csv`** have one work item per open (Fail or Warning) finding, in priority order, with the same roll-up as Fix these first. Description carries the finding value, recommended action, why, suggested owner, effort and Microsoft Learn links. Severity is mapped to Priority (Azure DevOps 1 to 4, Jira Highest, High, Medium, Low), and the severity text is also in Tags (Azure DevOps) or Labels (Jira) and in the Description. The work item type is `Task`, which exists in every Azure DevOps process and Jira project type; change it in the file if you prefer another type. There is no `Severity` column because that field exists only on some Azure DevOps work item types and an unknown column stops the import. The Jira file repeats the `Labels` header on purpose, which is how Jira reads several labels. Azure DevOps imports up to 1,000 work items per file.

The hand-off files name people (display names and sign-in names), so store and share them like the rest of the output folder. Every cell is formula-safe, typographic punctuation in the work item text is converted to plain ASCII, and the Azure DevOps description is HTML-encoded.

### Owner names in evidence tables

When you expand the evidence under a finding and the rows are resources that have an owner, the table shows an **Owner** column with the owner's friendly display name (for example `Jane Doe`) instead of an account ID.

- **Which evidence gets it.** Tables of agents, apps and flows: those that already carried the owner as an account ID (stale apps, code apps, connector usage, orphaned assets, unused agents and flows, and similar), and agent and flow tables that did not show an owner at all (agent sharing, lifecycle, credentials, knowledge, triggers and access control, and flows found by the definition scan), where the script adds `Owner` as the last column from the inventory it already read. Evidence that is not a list of owned resources (tenant settings, policies, counts, role members, environment settings) is unchanged. An environment has no owner in the admin API, only the account that created it, so finding 2.4 (Environments created by non-admins) gets a `CreatedBy` column with the creator's display name next to `CreatedById`.
- **Where the names come from.** The same Microsoft Graph lookup that finds orphaned assets (`POST /v1.0/directoryObjects/getByIds` for users and service principals, up to 1,000 accounts per call), so there is no new permission. Each account is looked up once per run, and the accounts that no earlier step named (for example environment creators) go in one more batched call. An `Owner` value that is already a name (as in some Advisor and sharing tables) is left as it is.
- **Fallback.** An account without a display name shows its user principal name, and an account Graph does not return (or any run with `-SkipEntra`, `-AuthMethod Token` or a refused lookup) shows the account ID, so a missing name never hides the owner and never fails the report. A refused lookup adds a limitation to the report, not a finding. A deleted or disabled owner is labeled as in the orphaned asset findings, and an agent, flow or app whose name is shared by several resources with different owners in one environment gets no `Owner` rather than a guess.
- **Exports.** The report hides the account ID. In `evidence\*.csv` the same tables have `Owner` (the display name) and `OwnerId` (the account ID, added as the last column when at least one name was found), so a script that read the old `Owner` column of account IDs should read `OwnerId`. With `-Redact` the owner names become `User 001` like every other person.

### Governance KPIs

The numbers the report tracks from run to run are the **Key numbers** of the Summary, finding 14.8 (Governance KPIs, this run), `run-summary.json` and the KPI trend of the drift report. They are in four groups: **Estate** (environments, managed environments %, environments in a group %, rule-set types configured, data policies, agents with their published and never published counts, agents with an Entra Agent ID, apps, flows and makers), **Exposure** (unauthenticated agents, agents shared with the entire tenant and agents using maker credentials, each also counted for published agents only, autonomous agents and orphaned assets), **Capacity and usage** (highest Dataverse capacity use %, which is left out when no use could be read, capacity types over their entitlement, Copilot Credits consumed in the window, apps in managed environments, unused apps, sites without traffic, published agents with no credit use, flows with no runs (sample) and environments drawing on the credit tenant pool) and **Other** (accepted risks, with `-ExceptionsPath`). Each number says what it is out of, and its state word comes from a rule that judges it against the size of the group it is counted in; an optional feature, such as the share of managed environments, carries no state. **Appendix > Terms and numbers** lists every number with what it counts, what it is out of, its state rule and its name in `run-summary.json`. A KPI key is never renamed or removed, because the drift trend matches by name. Run monthly and keep the run folders side by side to see the trend in the [drift report](#tenant-configuration-drift), or pass `-BaselinePath` for a single comparison.

### Executive overview

`executive-overview.html` is written with the HTML report. It is a short document for leadership that answers two questions: how risky is the tenant, and how much of the recommended work is urgent. Every number comes from the same findings as `report.html`, and each fix links to its finding there. It opens with a title block (the run date and a map of the three documents: Full report, Executive overview and, when it was written, Tenant drift, with the one you are reading marked **This page**), and it has a print layout of its own: one page when it lists six urgent or high-risk fixes or fewer and two pages when it lists more, up to ten (it never lists more than ten; the printed page says `Showing 10 of 43 urgent or high-risk fixes; the full list is in the roadmap of the full report` and counts the dates and decisions it leaves out, for example `Showing 3 of 9 dates`).

- **Where we stand.** The Summary's verdict band: the verdict sentence, the maturity scale and, when the run is not OK, the note that says Incomplete, Not reliable or Failed. Under it, five key numbers, each saying what it counts: urgent fixes (Critical), high-risk fixes (High), recommended fixes in total, urgent or high-risk quick wins, and Critical or High checks that could not be verified.
- **The fixes, listed.** Up to ten urgent and high-risk fixes, urgent before high risk and failed before partly met, each with what to do, why it matters, the suggested owner and the effort. Each title opens the finding in the full report, and a link goes to the roadmap for the rest.
- **Urgent and high risk.** A *fix* is an open gap: a control that failed or is only partly met (Fail or Warning). **Urgent** means Critical severity and **high risk** means High severity, the two groups the roadmap puts first (Contain, days 0-30, and Standardize, days 31-60). Findings that share a root cause, such as orphaned assets, count once, as in Fix these first. The page shows how many of the recommended fixes are urgent or high risk and what share of all fixes that is, split into failed and partly met controls and into Critical, High, Medium and Low.
- **Overall risk level.** The worst open gap sets the level. **Critical**: an urgent control is failing. **High**: no urgent control is failing, but an urgent control is only partly met or a high-risk control is failing. **Moderate**: no urgent gap and no failing high-risk control, but a high-risk control is only partly met or a medium-risk control is failing. **Low**: nothing above that is open. **Not rated**: fewer than 10 checks returned a result. The page also shows the maturity band and score, and warns when checks of Critical or High severity could not be verified (the real risk could be higher) or when accepted risks were left out.
- **Who acts and how much work.** The urgent and high-risk fixes by suggested owner role (the same roles as in [Owner routing and hand-off](#owner-routing-and-hand-off)), the effort mix (quick win, policy or process change, project), the assessment areas that hold most of them, and how many fixes fall into each 30/60/90-day window.
- **Dates that matter and decisions for you.** The first three dates of the Summary's **Dates that matter** (what comes first, then what took effect in the last 30 days), each with how many of your environments it hits and its Microsoft Learn page, and up to five decisions that still ask something (not adopted, to review or not read), each with its state word and suggested owner. Links go to the rest in the Summary of the full report.
- **Trend.** When earlier runs were found, the risk level and the number of urgent and high-risk fixes of each run, with the change since the previous run on the key numbers.

The risk level and the fix counts are also written to `run-summary.json` (`Risk`).

### Tenant configuration drift

At the end of every run the script looks for earlier runs of the same tenant and, if it finds one or more, writes `drift-report.html`, `drift-history.csv` and `drift-changes.csv` next to the report. You do not pass a baseline: the run folders only have to sit side by side. The page opens with the same title block as the executive overview (the run date and the map of the three documents) and has a print layout of its own with one **Print** button: it prints compactly, the first 15 rows of a long table, each with a line that says how many of how many (the sample's drift report is six pages on Letter and on A4).

**Which runs are used.** The script looks in the folder that contains the output folder (or in `-HistoryPath`) for folders with a `run-summary.json` and a `findings.json`, and uses the most recent `-MaxHistoryRuns` (24) of them. A folder is left out, and listed under *About this comparison*, when it belongs to another tenant (so one folder can hold the runs of several customers), was made with `-Redact` (its pseudonyms change from run to run, so names cannot be compared), is dated after the current run, or cannot be read. Earlier runs are only read. With no earlier run the page is not written, and the console says why.

**What it shows.** Each run is reduced to the same snapshot and the snapshots are compared in pairs, so the page combines the statistics of every run with the latest one:

- **Drift at a glance:** one verdict sentence in the Summary's band, beside the maturity scale with its change since the previous run: `Mixed:`, `Getting worse:`, `Improving:`, `Changed:` or `No drift:`, for example `Mixed: 3 controls got worse and 2 improved or were resolved since 2026-11-14.` Under it, seven numbers: the maturity score, the urgent and high-risk fixes, controls that got worse, controls that improved or were resolved, tenant configuration changes, and environments and agents added, removed or changed (the first two show their change since the previous run), plus the net change since the first run.
- **Trend:** the maturity score and the recommended fixes (urgent, high risk and other) of every run as charts, and the run history table (the same table as `drift-history.csv`) with each run's script version, risk level, counts, share of API calls that succeeded and scope.
- **Controls that drifted:** controls matched on check ID and title that got worse (including a control that moved from Info or Not verified into Warning or Fail), improved or were resolved, were accepted as a risk, or kept their result but changed their value (dates, times and "days from today" are ignored, and usage lists and the KPI summary are not compared because they change with use). A control that could not be read in one of the two runs is listed separately as a coverage change, not as drift.
- **Tenant configuration changes:** rows added, removed or changed in the tenant settings snapshot (2.3), the data policy inventory (4.1), admin role members (2.1), Conditional Access policies (5.1), cross-tenant connections (2.5), environment groups (3.7), environment management settings (11.8), Dataverse environment security settings (6.6), guest access (5.7), sharing limits (7.1, 9.4) and solution checker enforcement (7.6). A table is compared only when both runs could read it.

If a historical table's evidence file is missing or unreadable, the report records a limitation and skips that table's comparison. Other history remains usable. A verified empty table still participates in comparisons; missing evidence is never interpreted as proof that configuration was added or removed.
- **Environment and agent changes:** matched on their ID from `environment-profile.csv` and `agent-risk-register.csv`: added, removed, renamed, changed type, management, security group, retention, state, audit settings, System Administrator count, authentication, channels, publishing or owner. Better or worse follows the change in the risk score.
- **Controls that keep drifting:** controls that were fixed and then slipped back at least once, which need an owner or automation rather than another one-off change.
- **KPI trend and maturity by area:** every governance KPI and the score of each of the 18 areas over the most recent runs, with the change since the previous run colored by whether it is an improvement.
- **Every change between runs:** all changes between each pair of consecutive runs, newest first (also in `drift-changes.csv`).

**Reading it.** Runs made with different skip switches or by different script versions are not equally comparable, so the page notes a change of scope or version and shows each run's scope in the run history. A check that was added or renamed between versions shows up as a new problem or as no longer reported. The counts can differ slightly from *Since the last run* (`-BaselinePath`), which does not count a control that moved from Info or Not verified into Warning or Fail.

**With `-Redact`,** the drift report is redacted like every other file: names from earlier runs are registered and replaced, and the earlier wording of a changed value is not shown (it can name things that no longer exist). Earlier runs that were themselves made with `-Redact` are not used, so keep the unredacted run folders next to the shared copy. The earlier runs on disk are not changed.

### Accepting a risk

Some gaps are a deliberate decision, for example a public FAQ agent that does not ask users to sign in. Record them in an exceptions file and pass it with `-ExceptionsPath`. It answers checklist item 1.5 (exceptions recorded with an owner, rationale and expiry date). Start from [docs/exceptions-template.csv](docs/exceptions-template.csv) and copy each `Id` and `Title` from `findings.csv`. A file with the extension `.json` is read as a JSON array of objects with the same property names; anything else is read as CSV.

| Column | Required | Meaning |
|---|---|---|
| `Id` | Yes | The check ID, for example `9.1`. |
| `Title` | No | The finding title. Blank covers every finding with that ID. A full title (not case sensitive) covers one finding. `*` and `?` are wildcards. |
| `Reason` | Yes | Why the risk is accepted. |
| `Owner` | Recommended | Who is accountable for the accepted risk. |
| `ApprovedBy` | No | Who approved the exception. |
| `Approved`, `Reviewed` | No | Dates as `yyyy-MM-dd`: when the exception was approved and last reviewed. |
| `Expires` | Recommended | The last day the acceptance applies, as `yyyy-MM-dd`. |

How it works:

- **Only Fail and Warning findings can be accepted.** Pass, Info and Not verified findings never change. A result the script could not read is unknown, not accepted.
- **Accepted findings are not scored.** They leave the score, Fix these first, the roadmap and the open-items matrix, and an accepted Critical gap no longer holds a band at Developing. The summary always says how many risks are accepted and how many are Critical or High, and the Accepted risks section lists every one with its reason, owner and expiry. `accepted-risks.csv` is the register for audits, and `findings.csv` and `findings.json` keep the original result in `AcceptedFrom`.
- **An exception covers a whole finding**, not single assets in its evidence table. To keep other assets open, fix them or leave the finding unaccepted.
- **An expired row does not apply.** The finding is open again and the row is flagged. Invalid rows (a missing or malformed `Id`, no `Reason`, a date that is not `yyyy-MM-dd`) are not applied and are listed. A row that matches no open finding is listed too. When several rows match the same finding, the first one applies.
- **Finding 1.5** is a Warning when an active row has no owner or no expiry date, a row is expired or invalid, or a row was last approved or reviewed more than 90 days ago. Otherwise it is Pass, or Info when the file has no rows. Without `-ExceptionsPath` item 1.5 stays on the manual list.
- **Matching uses `Id` and `Title`**, not the `F001` key, which changes between runs. If a later version renames a finding, the row shows "No match"; leave `Title` blank or use a wildcard to keep it stable.
- **A blank `Title` also covers findings added later.** An exception for `15.2` with no title covers every Fail or Warning with that ID, including the Warning "Spending policies with no monthly limit" that this version adds. Give a title when you mean one finding.
- **With `-BaselinePath`**, a newly accepted gap is listed as "Risks accepted", not as resolved, and an acceptance that lapsed shows as "got worse".
- The script reads only this file. It cannot see exemptions granted elsewhere, such as data policy exemptions in the Power Platform admin center.
- **With `-Redact`**, owners and approvers are replaced like any other user, but `Reason` is free text: names the script knows are replaced and other names are not, so read the Accepted risks section before you share the report. The report lists this as a limitation.

An accepted risk is a decision, not a fix. Review the file at least every quarter and keep it under version control.

## What it checks

<!-- BEGIN CHECK SUMMARY (generated by tools\Export-CheckTable.ps1 from docs\check-reference.csv and docs\checks.md; do not edit by hand) -->
`Invoke-PPCSReview.ps1` raises 181 automated checks in 18 areas, one finding each in the report. Each check has a full entry (how it is rated, the Do and Why the report shows, Microsoft Learn links) in [docs/checks.md](docs/checks.md) and a one-row summary with the recommended setting in [docs/check-reference.md](docs/check-reference.md).

| Area | Checks | Full entries | One-row table |
|---|---:|---|---|
| <a id="1-governance-and-ownership"></a>1. Governance and ownership | 7 | [Entries](docs/checks.md#1-governance-and-ownership) | [Table](docs/check-reference.md#area-1-governance-and-ownership) |
| <a id="2-tenant-settings-and-admin-access"></a>2. Tenant settings and admin access | 20 | [Entries](docs/checks.md#2-tenant-settings-and-admin-access) | [Table](docs/check-reference.md#area-2-tenant-settings-and-admin-access) |
| <a id="3-environments-and-managed-environments"></a>3. Environments and Managed Environments | 13 | [Entries](docs/checks.md#3-environments-and-managed-environments) | [Table](docs/check-reference.md#area-3-environments-and-managed-environments) |
| <a id="4-data-policies-and-connectors"></a>4. Data policies and connectors | 12 | [Entries](docs/checks.md#4-data-policies-and-connectors) | [Table](docs/check-reference.md#area-4-data-policies-and-connectors) |
| <a id="5-identity-and-authentication"></a>5. Identity and authentication | 10 | [Entries](docs/checks.md#5-identity-and-authentication) | [Table](docs/check-reference.md#area-5-identity-and-authentication) |
| <a id="6-dataverse-and-data-protection"></a>6. Dataverse and data protection | 19 | [Entries](docs/checks.md#6-dataverse-and-data-protection) | [Table](docs/check-reference.md#area-6-dataverse-and-data-protection) |
| <a id="7-power-apps-and-power-pages"></a>7. Power Apps and Power Pages | 12 | [Entries](docs/checks.md#7-power-apps-and-power-pages) | [Table](docs/check-reference.md#area-7-power-apps-and-power-pages) |
| <a id="8-power-automate"></a>8. Power Automate | 12 | [Entries](docs/checks.md#8-power-automate) | [Table](docs/check-reference.md#area-8-power-automate) |
| <a id="9-copilot-studio-configuration-and-publishing"></a>9. Copilot Studio: configuration and publishing | 16 | [Entries](docs/checks.md#9-copilot-studio-configuration-and-publishing) | [Table](docs/check-reference.md#area-9-copilot-studio-configuration-and-publishing) |
| <a id="10-copilot-studio-knowledge"></a>10. Copilot Studio: knowledge | 5 | [Entries](docs/checks.md#10-copilot-studio-knowledge) | [Table](docs/check-reference.md#area-10-copilot-studio-knowledge) |
| <a id="11-copilot-studio-tools-mcp-and-autonomy"></a>11. Copilot Studio: tools, MCP and autonomy | 10 | [Entries](docs/checks.md#11-copilot-studio-tools-mcp-and-autonomy) | [Table](docs/check-reference.md#area-11-copilot-studio-tools-mcp-and-autonomy) |
| <a id="12-responsible-ai-and-quality"></a>12. Responsible AI and quality | 1 | [Entries](docs/checks.md#12-responsible-ai-and-quality) | [Table](docs/check-reference.md#area-12-responsible-ai-and-quality) |
| <a id="13-alm-and-devops"></a>13. ALM and DevOps | 3 | [Entries](docs/checks.md#13-alm-and-devops) | [Table](docs/check-reference.md#area-13-alm-and-devops) |
| <a id="14-monitoring-and-response"></a>14. Monitoring and response | 4 | [Entries](docs/checks.md#14-monitoring-and-response) | [Table](docs/check-reference.md#area-14-monitoring-and-response) |
| <a id="15-capacity-and-cost"></a>15. Capacity and cost | 13 | [Entries](docs/checks.md#15-capacity-and-cost) | [Table](docs/check-reference.md#area-15-capacity-and-cost) |
| <a id="16-compliance-and-privacy"></a>16. Compliance and privacy | 4 | [Entries](docs/checks.md#16-compliance-and-privacy) | [Table](docs/check-reference.md#area-16-compliance-and-privacy) |
| <a id="17-resilience-and-lifecycle"></a>17. Resilience and lifecycle | 3 | [Entries](docs/checks.md#17-resilience-and-lifecycle) | [Table](docs/check-reference.md#area-17-resilience-and-lifecycle) |
| <a id="18-usage-and-adoption-highest-used-not-used"></a>18. Usage and adoption (highest used, not used) | 17 | [Entries](docs/checks.md#18-usage-and-adoption-highest-used-not-used) | [Table](docs/check-reference.md#area-18-usage-and-adoption-highest-used-not-used) |
| **All areas** | **181** | [docs/checks.md](docs/checks.md) | [docs/check-reference.md](docs/check-reference.md) |
<!-- END CHECK SUMMARY -->

### All checks at a glance

The one-row-per-check table (what each check evaluates, the recommended setting and a Microsoft Learn link) is [docs/check-reference.md](docs/check-reference.md). Every check also has a full entry, with how it is rated and the Do and Why text the report shows, in [docs/checks.md](docs/checks.md).

## Risk signals behind the agent and environment ratings

The risk views add points for each signal that is present and list the signals beside every row so a rating can be challenged. Scores are capped at 100.

**Agent risk register** (Critical 60 and above, High 35, Medium 15, Low above 0):

| Signal | Points |
|---|---|
| No authentication, published (draft) | 35 (10) |
| Unauthenticated on an open channel | +15 |
| Open web or external channel, authenticated | 8 |
| Shared with the entire tenant | 12 |
| Usable from other Microsoft Entra tenants (multitenant) | 12 |
| Asks for sign-in only when a topic needs it | 6 |
| More than 5 co-authors | 4 |
| Maker credentials on tool operations | 8 |
| Write-like actions run as the maker | 14 |
| External-service connector | 6 |
| Web search grounding | 4 |
| Owner deleted or disabled | 8 |
| Autonomous (external trigger); also with maker credentials | 8; +14 |
| HTTP node with a dynamic URL (fixed URL) | 10 (4) |
| MCP or external agent actions | 5 |
| Azure Bot Service skills | 4 |
| Public website knowledge | 6 |
| General model knowledge | 2 |
| Possible hard-coded secret | 25 |
| SharePoint knowledge without sign-in | 20 |
| Low content moderation | 4 |

**Environment profile** (Critical 50 and above, High 30, Medium 15, Low above 0):

| Signal | Points |
|---|---|
| Dataverse for Teams environment (deprecated) | 3 |
| Not managed (recommended): default, production or developer / sandbox / other | 10 / 4 / 3 |
| No security group: production or sandbox / trial | 12 / 3 |
| Conversation audit logging off | 10 |
| Dataverse auditing off: production or default / other | 15 / 6 |
| Guest access to Dataverse allowed on production or default | 8 |
| Production backups kept 7 days | 5 |
| More than 25 assets in the default environment | 15 |
| Published agents with no authentication (per agent, up to 20) | 10 |
| Agents using maker credentials (per agent, up to 9) | 3 |
| More than 10 System Administrators / more than 5 (including administrators who hold the role through a team) | 15 / 8 |
| A default team holds an administrator or build role (rated Fail or Warning in 6.2) | 12 |
| A team with guest members holds an administrator or build role (rated Fail or Warning in 6.2) | 8 |
| Draws on the credit pool with no allocation | 5 |
| Environment not in a Ready state | 8 |
| No assets after 90 days | 3 |

## What it does not check

The script is deliberately honest about its limits.

**Framework items that need a person.** Items such as the governance charter and RACI, intake and approval workflow, maker training, exception management (until you pass `-ExceptionsPath`), SIEM ingestion and detections, alerting, the incident response runbook, DPIA and sensitive data in agents, and evaluation and testing practice are listed in the report's **Manual checks** section, grouped by area, with what to check, how to verify it and the target state. That list is built from the framework checklist. The script carries a compressed copy of it, and a `PPCS-Checklist.csv` next to the script (or passed with `-ChecklistPath`) is used instead when present. The file has the columns `Id, Topic, Feature, Check, Verify, Target, Priority` (optional extra columns `Why`, `Reference`, `Framework`). The framework document is the source of both copies: run `.\tools\Export-Checklist.ps1` to rebuild the CSV and the built-in copy after the document changes, and `.\tools\Test-Checklist.ps1` to confirm they are present, current and identical. Only if neither copy can be read does the report lose its manual items and coverage and default findings without their own severity to Medium (so the Critical and High counts, the roadmap and Fix these first can differ); the script then warns and records it in the report's limitations.

**Settings the script does not read yet.** The script reads these only where a documented read path exists. The items below are worth reviewing by hand until a check can be added.

| Setting | Where to look | Microsoft Learn |
|---|---|---|
| Control maker credential options (end-user, maker or both) | PPAC > environment or environment group > Settings > Features. The script reports observed maker-credential use (11.2) but not the configured policy. | [Control maker-provided credentials for authentication](https://learn.microsoft.com/en-us/microsoft-copilot-studio/configure-no-maker-authentication) |
| Sharing agents with embedded maker credentials (preview) | PPAC > Security > Threat detection | [Control sharing agents with embedded maker credentials](https://learn.microsoft.com/en-us/power-platform/admin/security/control-sharing-agents-with-embedded-maker-credentials) |
| External threat detection for agents (preview) | Copilot Studio security settings | [Enable external threat detection and protection](https://learn.microsoft.com/en-us/microsoft-copilot-studio/external-security-provider) |
| Direct Line "Require secured access" per agent | Copilot Studio > agent > Settings > Security | [Configure web and Direct Line channel security](https://learn.microsoft.com/en-us/microsoft-copilot-studio/configure-web-security) |
| Client application access control | PPAC > environment (Managed Environments) | [Control which apps are allowed in your environment](https://learn.microsoft.com/en-us/power-platform/admin/control-app-access-environment) |
| Customer Lockbox | PPAC > Security > Overview (Managed Environments) | [Customer Lockbox](https://learn.microsoft.com/en-us/power-platform/admin/about-lockbox) |
| Block unmanaged customizations | PPAC > environment > Settings > Product > Features | [Block unmanaged customizations in Dataverse](https://learn.microsoft.com/en-us/power-platform/alm/block-unmanaged-customizations) |
| Purview integration for Copilot Studio (DSPM for AI, auditing, sensitivity labels, DLP, insider risk, retention) | Microsoft Purview portal | [Microsoft Purview and Copilot Studio](https://learn.microsoft.com/en-us/purview/ai-copilot-studio) |
| Connection ownership and sharing, and custom connector authentication | PPAC > Connections; Power Automate > Custom connectors | [Data policies for custom connectors](https://learn.microsoft.com/en-us/power-platform/admin/dlp-custom-connector-parity) |
| Other tenant settings not listed above (for example Copilot Studio authors, flow run resubmission) | PPAC > Settings. The tenant settings snapshot (2.3) lists whatever the service returns. | [Tenant settings](https://learn.microsoft.com/en-us/power-platform/admin/tenant-settings) |

**Microsoft 365 Copilot and Cowork settings the script does not read.** The script reads the Copilot settings listed under [Tenant settings and admin access](docs/checks.md#2-tenant-settings-and-admin-access), [Copilot Studio: configuration and publishing](docs/checks.md#9-copilot-studio-configuration-and-publishing) and [Capacity and cost](docs/checks.md#15-capacity-and-cost), using the read paths Microsoft documents. These are not read, so check them in the admin center:

| Setting | Where to look | Microsoft Learn |
|---|---|---|
| Which AI models and model providers Copilot and Cowork may use (for example the Anthropic models) | Microsoft 365 admin center > Copilot > Settings | [Manage Copilot Cowork for your organization](https://learn.microsoft.com/en-us/copilot/cowork/cowork-admin-governance) |
| Cowork Browsing (whether Cowork may complete web tasks in Microsoft Edge for a user) | The Cowork Browsing tenant setting in the Microsoft 365 admin center | [Manage Copilot Cowork for your organization](https://learn.microsoft.com/en-us/copilot/cowork/cowork-admin-governance) |
| Auto-apply new services on a spending policy (newly supported services and agents join the policy on their own) | Microsoft 365 admin center > Copilot > Cost Management > Configuration, edit the policy | [Managing AI experiences enabled by usage-based billing](https://learn.microsoft.com/en-us/copilot/implement/usage-based-billing-manage-copilot-credits) |
| The discovery setting "AI experiences enabled by usage-based billing" (it controls visibility only; spending policies decide access) | Microsoft 365 admin center > Copilot > Settings > AI experiences enabled by usage-based billing | [Discovery setting for AI experiences enabled by usage-based billing](https://learn.microsoft.com/en-us/copilot/implement/discovery-setting-ai-experiences) |
| Copilot Cloud Policy settings other than the five the script reads (web search, image generation, the open file, Copilot Chat pinning and Admin Copilot) | Cloud Policy in the Microsoft 365 Apps admin center | [Configure Microsoft Copilot settings in the Microsoft 365 admin center](https://learn.microsoft.com/en-us/copilot/implement/configure-copilot-admin-center) |

**Cost, seat and access context the script does not read.** The seat activity (18.9), the credits used by funding class (15.2) and the Power Platform role assignments at the tenant scope (2.1) are read, with the permissions listed under [Access required](#access-required). These are not, and each row says why, so that nobody takes a missing number for zero:

| What | Why the script does not read it | Where to look | Microsoft Learn |
|---|---|---|---|
| How much of each spending policy's limit was used | No usage report is split by spending policy. The Cost Management usage reports are by user, security group, service and funding class, and the balance of a user names a policy only for that one named user, so a used-against-limit figure would be an estimate and none is shown. The Spend and capacity page lists the limits and alerts of each policy and the credits used by funding class. | Microsoft 365 admin center > Copilot > Cost Management | [Microsoft 365 Copilot usage reports overview](https://learn.microsoft.com/en-us/microsoft-365/copilot/extensibility/api/admin-settings/cost-management/usage-reports-overview) |
| Prices and currency amounts | No API the script reads returns a price. The Cost Management API says its reports return credits and no currency, invoice, price or settlement amounts, and the capacity, license, billing policy and entitlement reads return units, seats and policies. Pay-as-you-go is billed in Azure. | Your agreement, Azure Cost Management (pay-as-you-go) and the billing pages of the Microsoft 365 admin center | [Cost Management API overview](https://learn.microsoft.com/en-us/microsoft-365/copilot/extensibility/api/admin-settings/cost-management/overview), [Azure Cost Management](https://learn.microsoft.com/en-us/azure/cost-management-billing/costs/overview-cost-management) |
| Azure role-based access control | It is Azure, not Power Platform, so it is out of scope: the script does not list who holds an Azure role on the subscription behind a pay-as-you-go billing policy. | Azure portal > the subscription > Access control (IAM) | [What is Azure role-based access control?](https://learn.microsoft.com/en-us/azure/role-based-access-control/overview) |
| Power Platform role-based access control at an environment group or environment scope | The script lists the assignments at the tenant scope, which every environment group and environment inherits. Microsoft documents a preview search that returns the assignments at a narrower scope (a read, although it is a POST) and a list for each scope. A call for each environment group and each environment, and a place on the People and access page for an environment group, have not been added yet. | The Authorization API or the Power Platform CLI (`pac authorization`) | [Search role assignments](https://learn.microsoft.com/en-us/rest/api/power-platform/authorization/role-based-access-control/search-role-assignments) |
| Who an individual app, flow or agent is shared with, by name | The inventory and the sharing reads return only how many users and groups an app or flow is shared with (the script uses those counts, and the agent risk register has the editors and viewers of each agent). Microsoft documents the names only as one read for each app or flow in the Power Platform administration PowerShell module, which means one call for each asset, and the names of every person an asset is shared with are personal data. | The maker portal (Share) or `Get-AdminPowerAppRoleAssignment` and `Get-AdminFlowOwnerRole` for one app or flow | [Get-AdminPowerAppRoleAssignment](https://learn.microsoft.com/en-us/powershell/module/microsoft.powerapps.administration.powershell/get-adminpowerapproleassignment?view=pa-ps-latest) |
| Custom Dataverse roles that carry administrator or maker privileges | A role's privileges can be read in each environment, but Microsoft publishes no list of the privileges that make a role administer or build, so a rule would be a guess and would flag roles wrongly. The script matches the built-in roles by name (in English). | Power Platform admin center > the environment > Settings > Users + permissions > Security roles | [Security roles and privileges](https://learn.microsoft.com/en-us/power-platform/admin/security-roles-privileges) |

**Coverage limits.**

- Dataverse reads cover every environment that has a Dataverse URL unless you set `-MaxDataverseEnvironments` (default, production and sandbox first). A limit that bites labels the findings of those steps **Sample**, and the console, each affected finding, the Coverage notice in every report, **Appendix > Getting more coverage** and `run-summary.json` (`Coverage`) say how many environments were covered and which value scans them all. The same holds for `-MaxEnvironmentSettingsCalls`, `-MaxEntitlementEnvironments`, `-MaxAppSharingEnvironments` and `-FlowRunSampleLimit`. The limits that work per environment (`-MaxAgentComponentsPerEnvironment`, `-MaxFlowDefinitionsPerEnvironment`, `-MaxTeamsPerEnvironment`) and the page caps are listed in [Scan limits and large tenants](#scan-limits-and-large-tenants).
- Team and role counts are the people recorded in Dataverse that the signed-in user can read. A Microsoft Entra group team lists only people who have signed in to the environment, so it can be smaller than the group, and it can still list a person removed from the group until their next sign-in. Access teams are counted, not listed. Group membership in Microsoft Entra ID, group owners and nested groups are not read. Custom roles that carry administrator or maker privileges are not evaluated (the table above says why), and built-in role names are matched in English.
- Some Dataverse reads are new and have not been confirmed against every tenant (team filters on roles, grouped team member counts, business unit user counts, bulk delete job criteria). When one fails, the finding says so instead of guessing, and `api-log.csv` shows which calls worked.
- Several `api.powerplatform.com` operations are preview, and the BAP calls are best-effort fallbacks. Review `api-log.csv` after the first run to see which calls worked in your tenant.
- Most Microsoft 365 Copilot endpoints are Microsoft Graph beta, which Microsoft can change. An answer that does not have the documented shape is Not verified, a setting that only a group-level Cloud Policy configures cannot be read, an empty list is reported as "returned none" and never as a Pass, and the checks have not been run against a live tenant while the script was written. Spending policy services, groups and alerts are read for the first 100 enabled policies and the agent catalog for up to 50 pages; a longer list is labeled Sample.
- Heuristic findings (secret scanning, write-like tool names, consumer-connector lists) can produce false positives and false negatives.
- Usage lists come from Advisor, Copilot credit consumption (the entitlement insight call or, when it is refused, the Copilot Credit usage report) and a flow run sample. They show where to look, not complete usage.
- The Estate, People and access, and Spend and capacity pages only explain what the checks already read, so a limit of a check is a limit of its page, and a source that was refused, skipped or empty says Not read there and is never shown as 0. They do not read the storage use of single environments, how much of each spending policy's limit has been used, or any price (see the table above). Whether an assigned Copilot seat is used is read from the Microsoft 365 Copilot usage report and says Not read when that report is skipped, refused or not in the documented shape; the idle seats are a lower bound, and a tenant that conceals user names in reports gets counts only. The People and access page does not cover custom Dataverse roles, Entra roles other than Global, Power Platform and Dynamics 365 Administrator, Azure roles, Power Platform role-based access control at an environment group or environment scope, who owns a site or a Teams team, or who an individual app, flow or agent is shared with, and it cannot name an account that is only PIM eligible or a person who holds Bot Contributor or Bot Author directly. The Estate page does not see connections or built-in actions, and a maker is an owner account. See [What the new pages answer](#what-the-new-pages-answer).
- Results are a point-in-time read. Re-run and compare with `-BaselinePath`.

## Data handling and safety

For a one-screen answer to "is it safe to run this?", see [docs/security.md](docs/security.md#is-it-safe-to-run-this). The rest of this section is the detail.

- **Read-only.** The script never creates, changes or deletes anything in the tenant. The only POST requests are reads that the service requires as a POST: the inventory query and, only when the older credit consumption call is refused and `-SkipCreditReport` is not used, one request for the Copilot Credit usage report, which the service builds in the background (it reads consumption and changes nothing in the tenant).
- **Tokens and credentials stay in memory.** The script never writes a token to disk (the optional Az.Accounts, Power Apps admin, MSCommerce and MicrosoftTeams modules keep their own sign-in caches). Prefer `PPCS_ACCESS_TOKEN` to `-AccessToken` so a token stays out of shell history. An application sign-in (`-AuthMethod ClientSecret` or `Certificate`) takes the client secret and the PFX password from the environment variables `PPCS_CLIENT_SECRET` and `PPCS_CERTIFICATE_PASSWORD` only, never from a parameter. They are kept in memory, removed from every error text before it is shown or written, never written to the console, `api-log.csv`, `run-summary.json`, a checkpoint, `partial\` or `PPCS-error.log`, and dropped when the run ends; a certificate's private key stays in the certificate store or the PFX file. See [Sign-in and tokens](docs/security.md#sign-in-and-tokens).
- **Secrets are not recorded.** The secret scans in flows and agent topics report that a key, token or password-like value exists, never the value. Where evidence names a destination (agent HTTP nodes, knowledge sources, flow actions, service endpoints), only the host is recorded: a user name, password, query string or fragment in a URL is dropped.
- **The output folder contains tenant data** such as user names, environment names and agent names. The script does not change the folder's permissions, so store and share it accordingly, or run with `-Redact` for a copy that is safer to share (see [Sharing a report safely](#sharing-a-report-safely)). `.gitignore` excludes `PPCS-Review-*/`, `exceptions*.csv`, `redaction-map*.csv` and `ppcs-checkpoint*/` next to the script so they are not committed by accident. A checkpoint folder (only with `-CheckpointPath`; see [Continuing an interrupted run](#continuing-an-interrupted-run)) holds the real names even with `-Redact`, so it is not for sharing; the script refuses one inside the output folder and deletes it when the reports are written.
- **Some files are personal data.** The makers, the owners, the hand-off files and the privileged-access register name people and their accounts (the Estate and People and access pages and their files, `owner-outreach.csv` and the work item files). Treat them as personal data in your organization; `-Redact` replaces the names.
- **The console is not redacted.** Neither are PowerShell transcripts. The console shows the account you signed in as (or the application ID of an application sign-in), the tenant, your output folder, counts, times and the titles of the most urgent findings. Do not paste it into a public issue without reading it.
- **Names from the tenant are treated as hostile.** Any maker can name an app, flow or agent `<script>...` or `=cmd|...`. The HTML report encodes every name, and every page carries a Content-Security-Policy that allows only the report's own script and loads nothing from outside. The Word and PowerPoint files clean and XML-escape every name, hold no macros, embedded objects, images, external templates or links to files (the only fields are the contents list and page numbers), and link only to Microsoft Learn and the one related tool named in the report. CSV cells that start with `=`, `+`, `-`, `@`, a tab or a carriage return are prefixed with an apostrophe so a spreadsheet shows them as text instead of running a formula (the apostrophe is part of the cell in the file; a script that reads these CSV files should strip it).
- **Network.** The script contacts only Microsoft endpoints: `login.microsoftonline.com`, the Power Platform and BAP APIs, Microsoft Graph, and your Dataverse environment URLs. With `-UseAdminModules`, the MSCommerce, MicrosoftTeams and Power Apps admin modules also contact their own Microsoft services when they sign in and read. An access token is sent only to those hosts (the Dataverse host must be a Dynamics 365 domain), and a next link in a response is followed only on the same host. The report links to Microsoft Learn pages and, for the author's profile and a related tool, to two other sites; it fetches nothing. Its buttons (Print, Copy link and Copy as ticket) work in your browser only: they build text from what is on the page, use your clipboard or the print dialog, and send nothing anywhere.
- **More detail.** [docs/security.md](docs/security.md) describes the threat model, what is written to disk, what `-Redact` does and does not remove, and the residual risks. To report a vulnerability, see [SECURITY.md](SECURITY.md).

### Sharing a report safely

By default the output folder names real users, environments, agents and URLs, so treat all of it as confidential. To share a copy with a vendor, in a support case or in a blog post, run with `-Redact` (and, if you want to un-redact later, `-RedactionMapPath` with a file **outside** the output folder):

```powershell
.\Invoke-PPCSReview.ps1 -Redact -RedactionMapPath D:\private\redaction-map.csv
```

- **What is replaced.** Every value gets the same pseudonym in every file (`report.html`, `report.docx`, `report.pptx`, all CSV files, `findings.json`, `run-summary.json`, `api-log.csv`, `usage-*.csv` and `evidence\*.csv`): the Word and PowerPoint files, their document properties (title, subject and author) included, follow the same rules as the HTML report. Environments become `Environment 001`, agents `Agent 001`, apps `App 001`, flows `Flow 001`, Power Pages sites `Site 001`, data policies, advanced connector policies, Copilot Credits spending policies and Teams policies `Policy 001`, environment groups `Environment group 001`, security groups `Security group 001`, Dataverse teams `Team 001`, business units `Business unit 001`, and people `User 001` (or `user001@redacted.example` for an account; a guest sign-in name such as `alex_fabrikam.com#EXT#@contoso.onmicrosoft.com` is replaced as a whole too, also when no check registered it, for example an administrator who left between two runs and appears only in the drift report). On the Data policies page and its CSV files that includes policy names and IDs, the people who created or changed a policy, environment group names, custom connector names and IDs, and the hosts and patterns in custom connector URL patterns and connector endpoint rules (a pattern that names a host is replaced as a whole and its host is replaced everywhere it appears). The customer name, tenant ID and domain, the run-by user, Dataverse organization URLs, SharePoint and Power Pages URLs, IP ranges and every GUID (including request IDs) are replaced too. Microsoft Learn links and the report's product text stay as they are.
- **How it works.** The checks, scores, counts, rankings and charts run on the real values and only the output is redacted, so a redacted report reads exactly like the original. The script collects the names it saw (inventory, owner lookup, evidence tables) and replaces them as whole words, longest first and ignoring case, together with patterns for email addresses, GUIDs and tenant, Dataverse, SharePoint and Power Pages hosts. Pseudonyms are numbered in sorted order within each kind and are not derived from the real value, so they cannot be reversed without the map.
- **What it leaves alone.** A name that is an ordinary word, such as an environment named `Production` or an agent named `Test` (or a word the report's own text uses), is not replaced, because replacing it everywhere would garble the report and it identifies no one. The same goes for a host with no dot that is an ordinary word, such as the placeholder host `dataverse` in an agent HTTP request. Names shorter than three characters are not replaced either. Redaction is best effort: text that names something the script did not collect (for example the name of an agent topic inside an error message) can survive, so review the files before you share them.
- **Check after writing.** The script scans every text file in the output folder, and the text inside `report.docx` and `report.pptx`, for a registered value or for any email address, GUID or tenant host that is left. It prints `Redaction check: passed`, or warns, lists the files (never the values) and records a limitation in the report and `run-summary.json`. The report cover and footer say the output is redacted, and `run-summary.json` has `"Redacted": true`.
- **The map.** `-RedactionMapPath` writes a CSV (`Pseudonym`, `Original`, `Kind`) so you can look up the real value behind a pseudonym, for example a request ID for a support case. It holds the real names: keep it private. The script refuses a path inside the output folder and warns each time it writes the file. No map is written unless you supply the parameter.
- **Baselines.** Findings are matched on check ID and title, and some titles contain names, so do not use a redacted run as `-BaselinePath` for a later unredacted run: its pseudonyms will not match and the comparison will list those findings as new and no longer reported. A redacted run can use an unredacted baseline; the comparison is built on the real names and the section is redacted like the rest.
- **Drift report.** The tenant configuration drift report is redacted like the rest, and `executive-overview.html` too. Earlier runs are read from their unredacted folders: their names are registered and replaced, and the earlier wording of a changed value is not shown. Runs that were made with `-Redact` are not used as history, because their pseudonyms change from run to run. Keep the unredacted run folders next to the shared copy, and share only the redacted folder.

## Troubleshooting

**First run failed, or the result looks wrong?** Open [docs/troubleshooting.md](docs/troubleshooting.md): a decision tree for the common first-run failures, then one row for each symptom.

- **Wrong tenant, no role, PIM not activated:** the console prints a warning with numbered advice and the result says `NOT RELIABLE`.
- **A sign-in error:** the `ERROR`, `Try` and `Details` lines name the cause (AADSTS90002, 50020, 53003, 65001 and the rest) and the action.
- **Not verified findings:** **Appendix > Getting more coverage** (also `CoverageGaps` in `run-summary.json`) groups them by cause with one action each; `api-log.csv` has every call and its error.
- **Slow, or it looks stuck:** a long step prints a progress line every 15 seconds. Use `-Profile Quick` or a scan limit.
- **The report opens but a button does nothing, Ctrl+F finds nothing on other pages, or the printout is very long:** the table in [docs/troubleshooting.md](docs/troubleshooting.md) has a row for each.
- **Ctrl+C:** what was found is kept under `partial\`. To be able to continue a long run, start it with `-CheckpointPath` (see [Continuing an interrupted run](#continuing-an-interrupted-run)).
- **Before you share anything:** run with `-Redact`. The console and transcripts are not redacted.

## Repository contents

| Path | Purpose |
|---|---|
| `Invoke-PPCSReview.ps1` | The review script. It includes a compressed copy of the checklist (the `EMBEDDED CHECKLIST` block), used when no CSV is found next to it. |
| `PPCS-Checklist.csv` | The <!--n:items-->167<!--/n--> framework checklist items the script reads for its manual-checks list, coverage and default severities. Generated from the framework document. A CSV next to the script overrides the built-in copy. |
| `PowerPlatform_CopilotStudio_Security_Review_v2.docx`, `.pptx` | The assessment framework the checks and scoring follow. The `.docx` is the source of `PPCS-Checklist.csv`. |
| `README.md`, `CHANGELOG.md`, `LICENSE` | This file, what changed in each version, and the MIT License for this repository. |
| `CONTRIBUTING.md` | How to propose a change, the ground rules, how to add a check, the console conventions and the checks to run before a pull request. |
| `SECURITY.md`, `docs/security.md` | How to report a vulnerability, and the threat model, data written to disk, redaction limits and residual risks (with the one-screen "Is it safe to run this?"). |
| `docs/troubleshooting.md`, `docs/after-the-run.md`, `docs/reading-guide.md`, `docs/glossary.md` | The first-run decision tree and the table of symptoms, what to do with the results in order, which page answers which question by role, and one line for each term. |
| `docs/scheduling.md` | How to run the review every month or week and be told when something needs attention: choosing a schedule, the exit codes of the review and the alert, the Teams, Slack and JSON delivery, Windows Task Scheduler, cron and systemd examples, safe storage and retention, the watchdog for a schedule that stopped, and many tenants. See [Running on a schedule](#running-on-a-schedule). |
| `docs/service-principal.md` | Unattended sign-in as an application (`-AuthMethod ClientSecret` or `Certificate`): the verified setup step by step, the Microsoft Graph application permission for each check, what an app-only run can and cannot read, rotation and storage of the credential, and GitHub Actions and Azure Pipelines examples. |
| `docs/checks.md`, `docs/check-reference.md`, `docs/check-reference.csv` | The full entry of every check (how it is rated, Do, Why, Learn), the generated table of every check with the recommended setting, and the CSV that holds the "What it evaluates" and "Recommended setting" text. See [What it checks](#what-it-checks). |
| `docs/blog-post.md` | A blog post about version 2.3.0: how to run it, what to look at first, the answer-first paged report, the Estate, People and access and Spend and capacity pages, the Data policies page, scanning every environment by default, `-FailOn` for pipelines, `-Redact`, and why PowerShell 7 is now required. |
| `docs/exceptions-template.csv` | A starting point for the exceptions file passed with `-ExceptionsPath`. |
| `docs/sample-report/` | The sample report of a made-up tenant ("Contoso Energy") and the screenshots of its pages, generated by `tools\New-SampleReport.ps1`. See `docs/sample-report/README.md`. |
| `docs/index.html`, `docs/assets/`, `docs/.nojekyll` | The screenshot walkthrough that GitHub Pages serves from the `docs` folder: one plain HTML page, one stylesheet, one small script and the pictures of the console, every report page, the Word report and the deck (all made-up data). `docs/.nojekyll` makes Pages serve the folder as it is. See [What the report looks like](#what-the-report-looks-like). |
| `tools/Invoke-AllChecks.ps1` | Runs every check in `CONTRIBUTING.md` at once (PowerShell 7): the parse, lint, the check tables and every `tools/Test-*.ps1`, with a summary and a non-zero exit code on a failure. |
| `tools/Test-*.ps1` | The regression tests. None needs a tenant: they run the real script against made-up answers, and they run on PowerShell 7 (each starts with `#requires -Version 7.0`; only `tools/Test-PowerShell7Required.ps1` starts Windows PowerShell 5.1, to prove that the script refuses it). The header of each script says what it covers, and `CONTRIBUTING.md` lists them with the command to run each one. They run in CI on every push and pull request. |
| `tools/EndToEndMock.ps1` | The mock tenant ("Fabrikam Test Tenant") behind `tools/Test-EndToEnd.ps1`, which runs the whole review against it with no sign-in and no network: every file, consistent numbers, `-Redact` and the exit codes of `-FailOn`. `tools/Test-Checkpoint.ps1` uses it too, for a run that is stopped part-way and resumed with `-ResumeFrom`, and `tools/Test-AppOnlyAuth.ps1` uses it for an application sign-in (a mocked token endpoint that checks the client secret or the signed client assertion). |
| `tools/Export-CheckTable.ps1`, `tools/Test-ReadmeCoverage.ps1`, `tools/Test-ReadmeFiles.ps1` | Build the check summary above, `docs/check-reference.md`, the terms in `docs/glossary.md` (copied word for word from the script) and the counts the docs quote (`-Check` fails when they are out of date; `-CheckLinks` requests every Learn link); check that every finding in the script has an entry in `docs/checks.md`; and check that the Output files section of this README says what the appendix of the report says about each file. |
| `tools/Export-Checklist.ps1`, `tools/Test-Checklist.ps1` | Rebuild `PPCS-Checklist.csv` and the script's built-in checklist copy from the framework document, and check that the CSV is present, matches the framework document, equals the built-in copy and covers every check ID the script reports and every ID in the check reference. |
| `tools/New-SampleReport.ps1` | Writes the sample report from a made-up tenant (PowerShell 7). |
| `tools/Test-PagesSite.ps1` | Checks the Pages walkthrough (`docs/index.html`): no broken link or image, a strict Content-Security-Policy, nothing loaded from outside the site, and no sign-in address or code in this README. It is one of the `tools/Test-*.ps1` tests. |
| `companions/Send-PPCSAlert.ps1`, `companions/Register-PPCSSchedule.ps1`, `companions/templates/` | Scheduling and alerting for a finished run folder. They are not part of the review and never sign in or read a tenant: the alert decision (`alert.json`, `alert.md`, and an optional Teams, Slack or JSON post that is a dry run until `-Send`), the Windows Task Scheduler registration (`-WhatIf` first), and a GitHub Actions workflow and an Azure DevOps pipeline to copy (the `.template` files are not run here). `tools/Test-ScheduledRuns.ps1` tests them with no tenant. See [Running on a schedule](#running-on-a-schedule). |
| `tools/Test-CostAccessContext.ps1` | Checks the three reads of the cost, seat and access context (seat activity 18.9, credits by funding class 15.2, Power Platform role assignments 2.1): the documented shapes, a 200 answer in the wrong shape (Not verified, never "none"), concealed user names, an empty tenant, refused calls, paging, the call counts, `-Redact` and hostile names, and that no document still says these are not read. It is one of the `tools/Test-*.ps1` tests. |
| `.github/` | The CI workflow (`validate.yml`: the parse, lint, check tables, checklist and test steps on every push and pull request, with read-only permissions and the checkout action pinned to a commit), Dependabot, the pull request template and the issue forms (first-run problem, bug report). |
| `.gitignore`, `.gitattributes` | Exclude run folders; keep the script's and the checklist's encoding and line endings intact. |

## Related tools

- [Agent Governance Navigator](https://akadrno.github.io/agent-governance-navigator-site/) by GitHub user [akadrno](https://github.com/akadrno): an independent web tool that helps you choose the Microsoft tools, admin centers and products to govern, secure and manage your agents. Use it alongside this review to plan fixes for the Copilot Studio and agent findings.

It is linked from the report (About dialog, roadmap, agent risk register and appendix) and from here, nothing more. It is a separate third-party project with no license published in its repository, so none of its content or code is copied or bundled here, and the script never contacts it: the report only contains a link. It is not affiliated with this repository and is not an official Microsoft product.

## Contributing, license and contact

Problems and ideas are welcome as [issues](https://github.com/russrimm/PowerPlatformGOVerview/issues/new/choose): use the first-run problem form when a first run failed, and attach an `api-log.csv` made with `-Redact`. To change the script or the docs, read [CONTRIBUTING.md](CONTRIBUTING.md) first (it starts with how to propose a change): the script must stay UTF-8 with a byte order mark, CRLF line endings and ASCII-only text, and Windows PowerShell 5.1 must still be able to parse it so that it can refuse to run with the install command. The script and the tests under `tools/` need PowerShell 7.

### License

This project is licensed under the [MIT License](LICENSE). Copyright (c) 2026 Russ Rimmerman.

Questions or feedback: Russ Rimmerman, Principal Microsoft Cloud Solution Architect, [russ.rimmerman@microsoft.com](mailto:russ.rimmerman@microsoft.com), [linkedin.com/in/russrimm](https://www.linkedin.com/in/russrimm).

### Disclaimer and trademarks

This is a personal project, not an official Microsoft product. It is not supported or endorsed by Microsoft.

The script, reports, and related information are provided 'as is', without warranty of any kind, express or implied, including warranties of merchantability or fitness for a particular purpose. Findings are point-in-time informational guidance, not a guarantee of security or compliance. Validate findings against current Microsoft documentation before acting on them.

Microsoft and the names of Microsoft products and services referenced here are trademarks or registered trademarks of Microsoft Corporation. Other trademarks are the property of their respective owners. Use of these names does not imply endorsement or grant rights to use trademarks or logos. See the [Microsoft Trademark and Brand Guidelines](https://www.microsoft.com/en-us/legal/intellectualproperty/trademarks).

These notices do not replace or change the MIT License.
