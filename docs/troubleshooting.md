# Troubleshooting

Part of [PowerPlatformGOVerview](../README.md). Start with the decision tree if the first run failed or the result looks wrong. The table below it has one row for each symptom, and the sections at the end hold the long explanations. After a good run, see [After the run](after-the-run.md).

Three places say what went wrong, in this order: the end of the console (the RESULT block and any `ERROR`, `Try` and `Details` lines), **Appendix > Getting more coverage** in the report (the Not verified findings grouped by cause, with one thing to do for each, also in `run-summary.json` as `CoverageGaps`) and `api-log.csv` (every call, its status and the service's own error). Before you share any of them, run with `-Redact`: the console and transcripts are not redacted.

## First run failed? Which of these did you see?

```
+-- Before the sign-in code appeared
|     "cannot be loaded ... not digitally signed"        -> Unblock-File, then Set-ExecutionPolicy -Scope Process RemoteSigned
|     "running scripts is disabled on this system"       -> Set-ExecutionPolicy -Scope Process RemoteSigned (if your policy allows it)
|     "is not recognized" / the file cannot be found     -> wrong folder: Get-Item .\Invoke-PPCSReview.ps1
|     "A positional parameter cannot be found ..."       -> parameters must be named: -OutputPath .\out, not .\out
|     "-TenantId takes a domain such as ..."             -> use contoso.onmicrosoft.com or a tenant ID (a GUID), not an e-mail address or a URL
|     "ERROR  The output folder already contains N files" -> give -OutputPath a new folder, or add -Force
|     "-Format takes All, Html, Docx or Pptx ..."         -> use one or several of those four, separated by commas
|
+-- The sign-in code appeared, but the sign-in failed (ERROR, Try, Details)
|     "Cannot reach login.microsoftonline.com ..."       -> no internet, proxy or VPN problem
|     "Microsoft sign-in could not find the tenant."     -> AADSTS90002: wrong -TenantId (a domain or GUID, not an e-mail address or URL)
|     "This account does not belong to the tenant ..."   -> AADSTS50020: sign in with an account of that tenant
|     "A Conditional Access policy blocked the sign-in." -> AADSTS53003: ask your identity admin, or try -AuthMethod Az
|     "The sign-in client has not been approved ..."     -> AADSTS65001: admin consent, or your own -ClientId
|     "The sign-in was declined ..." / "The sign-in code expired ..." -> AADSTS70000 / 70008: run again and finish within the time it shows
|
+-- It finished, but the RESULT block says NOT RELIABLE, FAILED or INCOMPLETE
|     WARNING "The inventory is empty (0 environments)"  -> no role, PIM not activated, or the wrong tenant
|     WARNING "Cannot read the Power Platform inventory (HTTP 403)"       -> Power Platform Administrator, assigned directly; activate PIM; check the tenant
|     WARNING "The Power Platform API rejected the sign-in token (HTTP 401)" -> run again and sign in with an account of that tenant
|     FAILED, "calls got no answer"                      -> check your internet connection, proxy or VPN
|     FAILED, "were refused (HTTP 401 or 403)"           -> the account, its role (activate PIM) and the tenant
|     INCOMPLETE, "Not verified: N findings in M groups" -> Appendix > Getting more coverage: fix the first group, run again
|
+-- Some findings are Not verified
|     Power Platform API 403                             -> role, directly assigned, PIM; own -ClientId needs consent
|     Microsoft Graph 403                                -> Global Reader, or -SkipEntra / -SkipM365Copilot
|     Dataverse 403 for some environments                -> a security role there (System Administrator), or -MaxDataverseEnvironments
|     HTTP 429                                           -> throttled: the script waits and retries; run again later or lower the limits
|
+-- It seems stuck
|     last line "Advisor: reading recommendations..."    -> wait: several minutes in a large tenant (details below)
|     last line "Dataverse ...: n of N environments done" -> a line every 15 seconds: wait, or use -Profile Quick or -MaxDataverseEnvironments
|     a sign-in window opened                            -> -UseAdminModules: a module asks for its own sign-in; without the switch none opens
|
+-- I pressed Ctrl+C or closed the window
|     "Interrupted: N findings saved to ...\partial"     -> partial results only (api-log.csv, findings-partial.json, INCOMPLETE.txt); there is no resume: run again
|
+-- I am on Windows PowerShell 5.1
      "WARNING: Windows PowerShell 5.1 works but is slower ..." -> it works; PowerShell 7 is faster and tested more: winget install --id Microsoft.PowerShell
```

The numbered lines under each warning are the console's own advice; follow them in order. At a terminal the empty-inventory and 403 warnings end with `Continue anyway? [y/N]`: answer `n` to stop (exit code 1, nothing written) or `y` to carry on, knowing that the result says NOT RELIABLE. A log or a pipeline carries on without asking.

## One row for each symptom

| Symptom | Likely cause | What to do |
|---|---|---|
| `.\Invoke-PPCSReview.ps1` is not recognized, or the file cannot be found | PowerShell is in the wrong folder, or the ZIP was not extracted | Follow [Quick start, step 2](../README.md#2-download-and-open-the-script-folder). Use `Get-Item .\Invoke-PPCSReview.ps1` to confirm the file is in the current folder. |
| The script is not digitally signed, or running scripts is disabled | Windows blocked the downloaded file, or execution policy prevents scripts | Follow [Quick start, step 3](../README.md#3-allow-the-downloaded-script-to-run-if-needed). Organization-managed policy needs an administrator-approved solution. |
| `A positional parameter cannot be found that accepts argument ...` | Every parameter must be named | Write `-OutputPath .\out`, not `.\out`. |
| `ERROR  The output folder already contains N files` | The `-OutputPath` folder is not empty, and results of two runs must not be mixed | Give `-OutputPath` a folder that does not exist yet, or add `-Force` (the old files stay; the script warns). |
| `ERROR` with `Cannot reach login.microsoftonline.com or the Power Platform API.` | No internet, a proxy or a VPN is in the way | Check your internet connection, proxy and VPN. The script needs `login.microsoftonline.com`, `api.powerplatform.com`, `graph.microsoft.com` and the Dataverse hosts of your environments. |
| `ERROR` with `Microsoft sign-in could not find the tenant.` (AADSTS90002) | `-TenantId` is not a tenant the service knows | `-TenantId` is a domain such as `contoso.onmicrosoft.com` or a tenant ID (a GUID), never an e-mail address or a URL. Check the spelling, or leave it out to use your home tenant. |
| `ERROR` with `This account does not belong to the tenant you asked for.` (AADSTS50020) | You signed in with an account of another tenant | Sign in with an account of that tenant (a guest account works only if it was invited), or check `-TenantId`. |
| `ERROR` with `A Conditional Access policy blocked the sign-in.` (AADSTS53003), or device code sign-in is blocked | Your organization does not allow this sign-in method from here | Ask your identity administrator, or run from a device and a location the policy allows. If approved, install `Az.Accounts`, connect to the intended tenant with `Connect-AzAccount -Tenant "contoso.onmicrosoft.com"` and run with `-AuthMethod Az`, which uses a different sign-in client. |
| `ERROR` with `The sign-in client has not been approved for this tenant.` (AADSTS65001) | The sign-in client has no consent in this tenant | Ask a Global Administrator for admin consent, or use your own app registration with `-ClientId` that already has consent ([Using your own app registration](../README.md#using-your-own-app-registration-optional)). |
| `ERROR` with `The sign-in was declined or not completed.` (AADSTS70000) or `The sign-in code expired before the sign-in was finished.` (AADSTS70008) | The code was not entered, or the account did not approve it, in time | Run again and finish the sign-in within the time the console shows (it prints when the code expires). |
| `WARNING: Cannot read the Power Platform inventory (HTTP 403)`, or `The inventory is empty (0 environments)` | The account lacks the Power Platform Administrator role (a role that comes from a group does not count), the role is eligible through PIM and not activated yet, or this is not the tenant you meant | Follow the numbered lines the console prints: assign the role to the user directly, activate PIM, wait a few minutes, sign in again, and check the tenant it names. The result says NOT RELIABLE until it is fixed. |
| `WARNING: The Power Platform API rejected the sign-in token (HTTP 401)` | The token was rejected or has expired, or the account belongs to another tenant | Run again and sign in with an account of the tenant under review (`-TenantId`). A missing role is a 403, not a 401. |
| Many Not verified findings from `api.powerplatform.com` (401 or 403) | The signed-in user lacks the Power Platform Administrator role, a service principal was used, or the token lacks a delegated permission (the finding's Detail and `api-log.csv` show the service's message and name the permission when the service does) | Sign in as a user with the role. Service principals are not supported by the inventory API. If you use your own `-ClientId` app registration, follow [My app registration still gets 403](../README.md#my-app-registration-still-gets-403). |
| Finding 18.6 (and 18.7) is Not verified with HTTP 403 on `licensing/entitlements/MCSMessages/resources`, even with your own app registration and consent | The older entitlement insight call is deprecated in the Power Platform API reference, has no delegated permission you can add, and is reported to refuse such app registrations. The script then requests the Copilot Credit usage report, which needs a user with the Global Administrator, Power Platform Administrator or Dynamics 365 Administrator role | Sign in as such a user and run again (without `-SkipCreditReport`), or read the data in the Power Platform admin center under Licensing > Copilot Studio. See [Permissions and consent](../README.md#permissions-and-consent). |
| Not verified findings from the `EnvironmentManagement` calls in `api-log.csv` (401 or 403), such as the environment list or the environment settings findings (6.6, 9.6, 11.8) | The sign-in has no delegated Power Platform API permission for them. The [permission reference](https://learn.microsoft.com/en-us/power-platform/admin/programmability-permission-reference) lists `EnvironmentManagement.Environments.Read` for environments and `EnvironmentManagement.Settings.Read` for environment management settings | Sign in as a Power Platform Administrator. If you use your own `-ClientId` app registration, consent to those delegated permissions (see [Using your own app registration](../README.md#using-your-own-app-registration-optional)). The findings stay Not verified (never a pass) until the calls succeed. |
| Not verified findings from `graph.microsoft.com` (403) | Missing directory read rights or consent for the sign-in client | Use a user with Global Reader, grant consent, supply your own `-ClientId` (see [Using your own app registration](../README.md#using-your-own-app-registration-optional)), or use `-AuthMethod Az`. Use `-SkipEntra` to skip. |
| Not verified Microsoft 365 Copilot findings (403, or 404 for the agent catalog) | The sign-in client has no consent for the Copilot permissions (`CopilotPolicySettings.Read`, `CopilotSettings-LimitedMode.Read`, `PeopleSettings.Read.All`, `CopilotCostManagement-*`, `CopilotPackages.Read.All`, `LicenseAssignment.Read.All`), the role cannot read them, or the agent catalog needs a Microsoft Agent 365 license | Supply your own public-client `-ClientId` with those delegated permissions consented (see [Using your own app registration](../README.md#using-your-own-app-registration-optional)), use a role such as AI Administrator or Global Reader, or leave these checks out with `-SkipM365Copilot`. |
| Not verified self-service purchase or Teams Copilot policy findings with `-UseAdminModules` | The `MSCommerce` or `MicrosoftTeams` module is not installed, the sign-in failed, MSCommerce is not running on Windows, or the Teams module is signed in to another tenant | Install the module yourself (`Install-Module -Name MSCommerce -Scope CurrentUser` or `Install-Module -Name MicrosoftTeams -Scope CurrentUser`), sign in to the tenant under review and run again with `-UseAdminModules`. |
| A sign-in window opened in the middle of the run | You used `-UseAdminModules`: each admin module asks for its own sign-in | Sign in, or run without `-UseAdminModules`; without the switch no module is imported and no module sign-in window opens. |
| Not verified findings for a Dataverse environment (401 or 403) | The user has no security role in that environment | Add the user (for example as System Administrator). The other environments are still scanned, and the environment is not asked again by the later steps. To leave environments out on purpose, limit the scan with `-MaxDataverseEnvironments`. |
| The report says no environment reported a Dataverse URL and the Dataverse checks did not run | Neither the environment management API nor the BAP environment list returned a URL: the sign-in cannot read them, `-SkipLegacyApis` was used, or no environment has a Dataverse database | Sign in as a Power Platform Administrator and run without `-SkipLegacyApis`. Look at the `EnvironmentManagement` and `BAP: environments` rows in `api-log.csv`. |
| 404 from a Power Platform API endpoint | A preview endpoint is not available in this tenant or region yet | Verify the item manually. |
| The console seems stuck at `Advisor: reading recommendations...` | The step reads every Advisor recommendation and then the resources behind each one, which takes minutes in a large tenant. The script is not hung | Wait; see [The Advisor step](#the-advisor-step). |
| The console stays on a `Dataverse ...` line (or another per-environment step) for minutes | The step reads each environment one after the other, several calls each, and a large tenant, a slow environment or throttling makes that long. The script is not hung | Wait; a progress line appears every 15 seconds. See [Per-environment steps](#per-environment-steps). |
| HTTP 429 (throttled) | Too many calls | Re-run later or lower the scan caps; see [Throttling](#throttling). |
| "Not rated" or "Provisional" | Fewer than 10 scored checks, or 25% or more not verified | Fix the access problems listed in the appendix and run again. |
| `Interrupted: N findings saved to ...\partial` after Ctrl+C or a closed window | The run stopped before the reports were written | `partial\` holds `api-log.csv`, `findings-partial.json` and `INCOMPLETE.txt` (redacted with `-Redact`). The results are incomplete: do not use them for a decision. There is no resume; run again, with `-Profile Quick` first if time is short. |
| `ERROR` with `Details` pointing to `PPCS-error.log` | The run stopped with an error that is not a mistake in an input: a failed sign-in, a network error or an unexpected error | The `ERROR` and `Try` lines say the cause and the action. For more, run again with `-Verbose`; the call stack is in `PPCS-error.log`, in the output folder when the run already had findings and `-Redact` is off, otherwise in the current folder. Read it before you attach it. |
| No `drift-report.html`, and the console says no earlier run was found | There is no earlier run of this tenant in the folder that contains the output folder (or in `-HistoryPath`), or the earlier runs were made with `-Redact`, belong to another tenant, or have no `findings.json` | Keep the run folders side by side (use `-OutputPath` folders under one parent folder, or point `-HistoryPath` at it) and run again. The console names the reason the first skipped folder was left out; once the page is written it lists every folder that was not used. |
| `-OpenReport` printed a warning and nothing opened | No default browser, a headless or remote session | Open `report.html` from the folder the FILES block names. The exit code is not affected. |
| Windows PowerShell 5.1 prints `WARNING: Windows PowerShell 5.1 works but is slower ...` | The script runs on 5.1 but spends about 0.3 s of its own work per environment instead of 0.1 s, and is tested less | Run it with `pwsh` (`winget install --id Microsoft.PowerShell`). |
| `-Format` is refused | The value is not `All`, `Html`, `Docx` or `Pptx` | Use one or several of the four values, separated by commas (`-Format Html,Docx`); this also works when the script is started with `powershell.exe -File` or `pwsh -File`. |
| The console says the Word report or the deck could not be written | The document could not be built or the file could not be saved (for example the old file is open in Word and locked) | Read the reason in the warning and under Limitations. The run still wrote everything else. Close the file if it is open and run again, or use `-Format` to leave that document out. |
| The contents list in `report.docx` has no page numbers | The list is filled in when the file is written, so it works without refreshing, but the script cannot know the page numbers | Right-click the contents list in Word and choose **Update Field**, then **Update entire table**. |
| `Redaction check` warns that values survived | The script found a registered name, or an email, GUID or tenant host, that was not replaced (for example text split by markup, or a name the script did not collect) | Open the files the warning lists, edit them by hand and scan again before you share the folder. The report and `run-summary.json` list the files in a limitation. |
| `-RedactionMapPath` is refused | The path is inside the output folder, is a folder, or `-Redact` is missing | Give a file path outside the output folder (the map holds the real names) and add `-Redact`. |

## Long explanations

### The Advisor step

The step reads every Advisor recommendation and then the resources behind each one (all pages), one call after another. In a large tenant, or when the service throttles requests, that can take several minutes. The script is not hung. The step prints a line for each part: `Advisor: recommendation 2 of 12 (<name>): reading 212 resource(s); 640 read so far, 1m 05s elapsed...`, a line for each extra page, and a final `Advisor: collected ... resource(s) across ... recommendation(s) in ...`. A line that says `Advisor does not list resources for this recommendation, which is expected for a tenant-level recommendation` is normal: a recommendation that applies to the whole tenant (for example a missing catch-all environment routing rule) has no resource list, so the Advisor resources call answers HTTP 400 `does not support resource listing`. Its finding stays, points to the Actions page, and the final line counts it separately (`1 recommendation has no resource list`), not as a failed call. A line such as `Advisor: HTTP 429, the service is throttling requests; waiting 30 s before retry 2 of 4.` means the service asked the script to slow down, and it counts down in `still waiting` lines every 10 seconds; when the retries are used up the line says `giving up after 4 retries (HTTP 429); this read will be Not verified.` A message that says a call failed or was denied (HTTP 401 or 403) is followed by `the run continues`: that finding is Not verified. Each individual API request has a 300-second timeout by default (`-ApiTimeoutSec`), so a stalled request becomes a logged failure and the run continues. Increase the limit only for known slow reads; the total step can take longer because it includes multiple requests and retry waits.

### Per-environment steps

When more than 25 environments will be scanned the console says so first (`Dataverse checks will scan all 84 environments, one at a time: about ...`), and after 15 seconds the step prints `<step>: 3 of 84 environments done, 45 s elapsed...` and repeats it every 15 seconds, so you can see how far it is. Limit the run with `-MaxDataverseEnvironments` (for example `-MaxDataverseEnvironments 25`), `-MaxEnvironmentSettingsCalls` or `-SkipDeepScan`, or start with `-Profile Quick`, and use `-ApiTimeoutSec` to bound one stalled request. See [Scan limits and large tenants](../README.md#scan-limits-and-large-tenants) for the call counts and the time to expect.

### Throttling

The console says which step is waiting for a retry (`Tenant isolation: HTTP 429, the service is throttling requests; waiting 30 s before retry 2 of 4.`), and when the retries are used up (`giving up after 4 retries (HTTP 429); this read will be Not verified.`); each call is retried up to four times. The wait is the time the service names in its `Retry-After` header (seconds or a date, at most two minutes) on both PowerShell editions; without one it grows from 3 to 17 seconds. To use fewer calls, lower the scan caps.

## Still stuck?

Open an issue with the first-run problem form: version, PowerShell edition and operating system, the RESULT block, and an `api-log.csv` made with `-Redact`. Read the files before you attach them. To report a vulnerability, see [SECURITY.md](../SECURITY.md).
