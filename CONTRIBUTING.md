# Contributing

This is a personal project, but changes are welcome as issues or pull requests. Please read this first.

## Ground rules

- **Read-only.** A check must never create, change or delete anything in a tenant. Use a POST only when a read endpoint requires it (the inventory query, and the Copilot Credit usage report, which the service builds asynchronously: submit it once, never retry the submission, and follow only the operation and file addresses on the Power Platform API host).
- **Honest results.** If the data cannot be read, report Not verified (`Add-Unavailable`). Never report Pass for something you could not see. Check that a preview (Microsoft Graph beta) answer has the documented shape before you believe it: a missing property or an empty list is Not verified or "returned none", never "not configured" or a Pass. Give a Not verified finding a `-Source` that starts with the host (`api.powerplatform.com`, `$GraphHost`, `$BapApiHost`) or names Dataverse and then the path, and put the status in its `-Detail` (`Add-Unavailable` does both): the "Getting more coverage" summary (`Get-CoverageGap`) groups Not verified findings by that service and status, and finds the refused calls in the API log from the path.
- **Optional features are not gaps.** When a feature is each customer's decision (Managed Environments, default environment routing, the admin digest, IP firewall, cookie binding, sharing limits and similar), report Pass or Info with a "Recommended:" action. Reserve Fail and Warning for controls whose absence is a risk on its own.
- **Say what you could not confirm.** If a setting might exist but the API data does not show it (for example HTTP endpoint filtering rules, or a missing flow trigger setting), report Warning or Info and say so. Never present "not seen" as "does not exist".
- **US English** in all text.
- **Opt-in sign-ins.** A check that needs a PowerShell module with its own sign-in (MSCommerce, MicrosoftTeams) runs only behind a switch (`-UseAdminModules`). It imports a module that is already installed, runs read cmdlets only, never installs a module or signs a session out, and states in the report when the module cannot confirm the tenant.
- **Redactable output.** `-Redact` replaces names at the output boundary, so every file the script writes must go through it: write CSV with `Export-SafeCsv` (or `Write-PolicyCsv` for the large data policy tables, which applies the same rules), JSON through `Protect-Object` and HTML through `Protect-Html` (`Write-HtmlPage` does this for the extra pages next to `report.html`), and build file names from redacted text (`Protect-Text`). Text that goes into `report.docx` or `report.pptx` passes through `Get-OfficePlain` (and `Get-OfficeCell` for table values), which redacts first and then cleans the text; build a new Word or PowerPoint element only from the helpers that call it. A new evidence or usage column that holds a name of an environment, agent, app, flow, site, policy, group or person belongs in `$script:RedactionColumns` or `$script:RedactionUserColumns`. The check after writing scans every text file in the output folder, and the text inside the Word and PowerPoint files, so a file that skips redaction shows up as a warning.
- **Names are attacker-controlled.** Any maker can name an app, flow or agent `<script>...` or `=cmd|...`, and API responses are untrusted. Encode every tenant string with `Format-Html` where you build HTML (never write a tenant string into a script, a `href` or `src`, a class name or a selector), write CSV only with `Export-SafeCsv` (it prefixes cells that start with `=`, `+`, `-`, `@`, tab or carriage return with an apostrophe), and build file names from the finding ID and a sanitized slug, never from tenant text.
- **Record hosts, never URLs.** When evidence names a destination, record only the host (`Get-UrlHostName`, or `Get-HostFromUrl`, which drops the user name, password, query and fragment). Compare hosts on whole domain labels (`(^|\.)example\.com$`), never with a substring such as `-match 'azure'`, because a maker can name a host `azure-exfil.example.net`. Never record a secret, a token or a query string.
- **Tokens go through `Invoke-Api` only.** It sends a bearer token only to the hosts the run is set up for (`Test-TokenHost`) and follows a next link only on the same host (`Test-NextLink`). Do not call `Invoke-WebRequest` or `Invoke-RestMethod` with an `Authorization` header anywhere else, and do not write a token to a file, the API log or the console.
- **Bound the work a maker can cause.** A pattern that scans maker-written text (agent topic YAML, flow definitions) must not run quadratically: use `[ \t]*` for the indentation of a line, not `\s*`, which spans every blank line again from every line start. `tools\Test-Security.ps1` times the patterns on floods of blank lines.
- **Say how far a long loop is.** A step that makes calls for each environment or resource, one after the other, must create `$progress = Get-LoopProgress '<step>' <count> ['<noun>']` before the loop and call `Step-LoopProgress $progress` first in every pass (not at the end: a `continue` would skip it). It prints a line every 15 seconds and nothing for a fast run, and the line never holds a name, an address or a token. `tools\Test-StepProgress.ps1` finds loops over `$targets` and the other per-environment lists in the syntax tree and fails when one has no progress call.
- **A limit never hides what it cut.** A new limit on how many environments (or flows) a step covers uses `0` for no limit, takes the part to scan in the same order as the others (`Get-EnvironmentScanOrder`: Default, Production, Sandbox, then the rest), and calls `Add-CoverageRecord` with what it scanned out of the total, also when it scanned everything (add `-StepWide` when every finding of the step is affected, otherwise pass `-Coverage (Get-CoverageNote '<key>')` to the findings that are). The records feed the console lines, the Coverage notices in the reports, Getting more coverage and `run-summary.json`; do not write a limitation line on its own, and do not let a limit change an exit code. `tools\Test-EnvironmentCoverage.ps1` covers the pattern.
- **Keep the per-cell code cheap.** `Export-SafeCsv`, `ConvertTo-CellText` and `Format-HtmlTable` run for every cell of every table and evidence file, which is millions of times for a large tenant, and a PowerShell function call costs far more than the work in it. They send a cell to a helper (`ConvertTo-IsoText`, `Resolve-OwnerLabel`, `ConvertTo-SafeCsvCell`, `Format-Html`) only when the cell can have the shape the helper changes, and decide per column once, not per cell. `Add-EvidenceOwner` and `Resolve-EvidenceOwnerName` read the owner column of a whole table with one call (`Get-EvidenceOwnerIdColumn`) and name each distinct account once, so do not add a function call per evidence row there either. If you teach a helper a new shape, change the test in front of its call in the same way and extend the corpus in `tools\Test-OutputFastPaths.ps1`, which keeps the original code as a reference and fails when the output differs by a single byte.

## Script encoding

`Invoke-PPCSReview.ps1` must be UTF-8 **with a byte order mark**, **CRLF** line endings and **ASCII-only** text. That is what lets it parse in both PowerShell 7 and Windows PowerShell 5.1. `.gitattributes` stops Git from rewriting it. Use `-` instead of an em dash and straight quotes.

## Adding a check

1. **Write the check** in a function and call it from `Invoke-Review` through the existing step wrapper, so one failure cannot stop the run. Raise findings with `Add-Finding` (or `Add-Unavailable` when a call failed). Give each one the framework ID, a short title, status, severity, confidence, value, detail, and a `-Recommendation` when there is something to do.
2. **Add a Why rule** to `$WhyRules` in `Get-WhyText`. Rules are first match wins, so put a title-specific rule before the generic rule for the same ID.
3. **Add a Learn rule** to `$LearnRules` in `Get-LearnLinks`, with the same ordering rule. Use real `learn.microsoft.com` pages and confirm each URL returns HTTP 200 at that address (a page that has moved redirects, so use the new address).
4. **Add an owner rule** to `$OwnerRules` in `Get-OwnerRoute`: the role best placed to fix it and an effort level (Quick win, Policy or process change, Project), with the same ordering rule. A finding with no rule falls back to its area's default owner. A new role must also be added to `$OwnerRoles`, which builds the Owner filter in the report.
5. **Update the README**: add an entry to the check reference under the right area (a bullet that starts with the ID, then the check title, how it is rated, Do and Why, Learn links). Keep the Do, Why and Learn text identical to the script. `tools\Test-ReadmeCoverage.ps1` skips a finding whose ID or title is built from a variable (for example a table-driven check), so check those entries by hand. If the check is the first to cover a checklist item (a new ID, or an ID listed in `-AlsoCovers`), update the item count under "What you get".
6. **Add the check to the table.** Add one row to `docs\check-reference.csv` (`Id`, `Check`, `Evaluates`, `Recommended`): `Check` must match the README entry title exactly, `Evaluates` says briefly what the check reads and tests, and `Recommended` is the setting that passes (use `N/A (informational)` when there is none, and `Recommended (optional)` for hardening each customer decides on). Then run `.\tools\Export-CheckTable.ps1`, which rewrites the "All checks at a glance" tables in `README.md` and `docs\check-reference.md` (area from the README heading, Learn more links from the README entry's first two Learn links). Never edit those tables by hand.
7. **Update `CHANGELOG.md`** and bump `$ScriptVersion` for a user-visible change.
8. **Drift report (optional).** A governance KPI needs nothing: it is added to `$script:Kpi` and shows in the KPI trend of the drift report, and `$KpiRules` says which direction is an improvement. A finding whose evidence is a configuration table (settings, policies, role members) shows up in the drift report when you add it to `$DriftTables` (finding ID, a title regular expression and the key columns that identify a row). Use a table whose columns are stable between runs; columns that change with use (counts of runs, last-modified dates) make every row look changed.
9. **Evidence of owned resources.** An evidence table whose rows are agents, flows or apps (an `Agent`, `Flow` or `App` column next to `Environment`) or that has an `Owner` column of account IDs gets the owner's friendly name from `Add-EvidenceOwner` when the report is written, so do not build the name into the check. Keep the rows plain (`Agent`, `Environment`, then your columns), keep an owner out of evidence that is not a list of owned resources, and never write `Owner` or `OwnerId` yourself on a table that `Add-EvidenceOwner` will handle. If the lookup needs accounts that Test-Owners does not read (for example the creator of an environment), the evidence needs a `CreatedById` column and `Resolve-EvidenceOwnerName` reads them in the same batched call.

## Checks to run before a pull request

These also run in CI (`.github/workflows/validate.yml`) on every push and pull request. The tests need PowerShell 7: run them from a PowerShell 7 prompt, or from any shell with `pwsh -File .\tools\Test-X.ps1` (see "Tests run on PowerShell 7" below).

```powershell
# 1. Parse on both PowerShell editions (the script supports both)
foreach ($exe in 'pwsh', 'powershell') {
    & $exe -NoProfile -Command "`$e = `$null; [void][System.Management.Automation.Language.Parser]::ParseFile('.\Invoke-PPCSReview.ps1', [ref]`$null, [ref]`$e); `$e.Count"
}

# 2. Lint: 0 errors expected; do not add warnings
Invoke-ScriptAnalyzer -Path .\Invoke-PPCSReview.ps1 -Severity Error, Warning

# 3. Every finding in the script appears in the README reference
.\tools\Test-ReadmeCoverage.ps1

# 4. The check tables (README.md and docs\check-reference.md) are current; add -CheckLinks to also request every Learn link
.\tools\Export-CheckTable.ps1 -Check

# 5. The checklist is present, matches the framework document and covers every check ID the script reports
.\tools\Test-Checklist.ps1

# 6. Evidence tables of owned resources show the owner's friendly name (runs without a tenant)
.\tools\Test-EvidenceOwner.ps1

# 7. Each report section is its own page, with Next and Previous links in navigation order (runs without a tenant)
.\tools\Test-ReportPaging.ps1

# 8. The governance checks added by the gap analysis behave as expected, against made-up answers (runs without a tenant)
.\tools\Test-GovernanceChecks.ps1

# 9. Hostile tenant text is encoded, CSV cells cannot start a formula, tokens go only to expected hosts, credentials in URLs are not recorded (runs without a tenant)
.\tools\Test-Security.ps1

# 10. The AI feature settings finding (9.6) behaves as expected, against made-up answers (runs without a tenant)
.\tools\Test-EnvironmentSettings.ps1

# 11. The Word report and the PowerPoint deck are valid Office files, safe with hostile text, match the HTML report, follow -Format and -Redact (runs without a tenant; add -OpenInOffice to also open them in Word and PowerPoint)
.\tools\Test-OfficeReports.ps1

# 12. The Data policies page, its CSV files and its Word and PowerPoint sections: where each policy applies, nothing claimed that was not read, hostile text, -Redact, CSP hashes and a large tenant (runs without a tenant; add -Full for 500 environments and 36 policies)
.\tools\Test-DataPolicyPage.ps1

# 13. Failed calls show the service's error code and message with no secret, a missing permission is named, and finding 18.6 falls back to the Copilot Credit usage report (runs without a tenant)
.\tools\Test-ApiFailures.ps1

# 14. Structured flow triggers keep inventory and usage findings readable without stopping later checks
.\tools\Test-FlowTrigger.ps1

# 15. Paged API responses distinguish valid empty collections from malformed answers
.\tools\Test-ApiPaging.ps1

# 16. Missing historical evidence is a coverage limitation, not added or removed configuration
.\tools\Test-HistoryEvidence.ps1

# 17. Finding links still navigate when clipboard copying is unavailable
.\tools\Test-FindingLinks.ps1

# 18. Retry-After, request IDs and Location headers are read from real HTTP responses (a server on the loopback address; no tenant). A Windows PowerShell 5.1 smoke test: it also runs on Windows PowerShell 5.1
.\tools\Test-ResponseHeaders.ps1

# 19. Evidence CSV files, report tables and the owner names in evidence tables take the fast path and write exactly what the original code wrote (no tenant)
.\tools\Test-OutputFastPaths.ps1

# 20. Not verified findings are grouped by cause with one action each, in the console, both appendices and run-summary.json (no tenant)
.\tools\Test-CoverageGaps.ps1

# 21. The -FailOn exit code gate counts the right findings and the real script exits with 0, 2 or 3 (no tenant)
.\tools\Test-RunGate.ps1

# 22. The long per-environment steps print their progress, stay quiet when fast and print no name, address or token (no tenant)
.\tools\Test-StepProgress.ps1

# 23. Every environment is scanned by default, a scan limit that bites is reported everywhere and never changes the exit code, and the drift report notes a change in coverage (no tenant)
.\tools\Test-EnvironmentCoverage.ps1

# 24. The counts the documents state (checks in the table, checklist items and coverage) agree with each other and with the data, and CHANGELOG headings are headings (no tenant)
.\tools\Test-DocsConsistency.ps1

# 25. The real script runs end to end against a mock tenant (no sign-in, no network; about 2.5 minutes): every file, consistent numbers, -Redact, exit codes. A Windows PowerShell 5.1 smoke test
.\tools\Test-EndToEnd.ps1

# 26. Checkpoint and resume: values read back as saved, a checkpoint is read as untrusted input, mismatches are refused, every result variable is saved, and a stopped run resumes with the same findings (no tenant; about 1.5 minutes). A Windows PowerShell 5.1 smoke test
.\tools\Test-Checkpoint.ps1

# 27. The Advisor step prints what it is doing, prints no token or URL, and an expected HTTP 400 is not counted as failed (no tenant)
.\tools\Test-AdvisorProgress.ps1

# 28. The tests follow the PowerShell 7 policy: #requires -Version 7.0 in every test except the Windows PowerShell 5.1 smoke tests, no Windows PowerShell child process, shell: pwsh in every workflow step except the smoke steps (no tenant)
.\tools\Test-TestPolicy.ps1
```

New functions should use singular nouns and avoid unused parameters so the lint warning count does not grow.

Run these checks with PowerShell 7. The finding-link check uses the installed Node.js runtime to exercise the generated report JavaScript; Node.js is needed only for this test, never to run a review or write a report.

## Tests run on PowerShell 7

`Invoke-PPCSReview.ps1` supports PowerShell 7 and Windows PowerShell 5.1, but the tests under `tools\` are written for PowerShell 7 only, and CI runs them there (`shell: pwsh`):

- Every `tools\Test-*.ps1` starts with `#requires -Version 7.0`, placed after the comment-based help block and before `[CmdletBinding()]`. Started in Windows PowerShell 5.1 it stops at once with `cannot be run because it contained a "#requires" statement for Windows PowerShell 7.0`.
- A test that starts a separate PowerShell process uses the one that runs the test, `(Get-Process -Id $PID).Path`, never the name `powershell` or `powershell.exe`.
- `tools\Test-TestPolicy.ps1` keeps this true (and runs in CI): it fails, with what to do, when a test has no `#requires` line, a tools script starts Windows PowerShell, a workflow step has no `shell:` or uses `shell: powershell` outside the smoke job, a test is not run by a `shell: pwsh` step, or a smoke test is not also run by a smoke step.
- The `Export-*.ps1` tools are not tests and run on either edition.

**The Windows PowerShell 5.1 smoke set.** The script still has code that exists only for Windows PowerShell 5.1, so one small CI job, `Windows PowerShell 5.1 smoke`, runs the parse check and three tests there (`shell: powershell`). Each of them also runs on PowerShell 7 in the main job, has no `#requires -Version 7` line, and starts its child processes with the edition that runs it. `tools\EndToEndMock.ps1`, which the first and third load, follows the same rule.

| Test | The Windows PowerShell 5.1 code in `Invoke-PPCSReview.ps1` it covers |
| --- | --- |
| `Test-EndToEnd.ps1` | The whole review on 5.1: `Export-Csv -NoTypeInformation` (`Export-SafeCsv` and the evidence files; without it a `#TYPE` line breaks the CSV), `Add-Type` for `System.IO.Compression` (Word and PowerPoint files), `-UseBasicParsing`, a JSON array that 5.1 returns as one object (the drift snapshot of the earlier run), and the exit codes. |
| `Test-ResponseHeaders.ps1` | `Get-HeaderValue`, `Get-RetryAfterSeconds` and `Get-HttpErrorHint` read headers by their members, because `System.Net.Http` is not loaded in 5.1; only the real `HttpWebResponse` objects of 5.1 exercise this. |
| `Test-Checkpoint.ps1` | `Read-CheckpointJson` leaves out `-Depth` when `ConvertFrom-Json` has none (a resume on 5.1), and a stopped run is saved and resumed by 5.1 itself. |

To run the smoke set locally on Windows PowerShell 5.1 (`powershell.exe` is 5.1, `pwsh.exe` is 7):

```powershell
foreach ($test in 'Test-ResponseHeaders', 'Test-EndToEnd', 'Test-Checkpoint') { powershell -NoProfile -File ".\tools\$test.ps1"; if ($LASTEXITCODE -ne 0) { break } }
```

Add a test to the smoke set only when it is the sole coverage of code that exists for Windows PowerShell 5.1 (a branch on the edition, a type or a switch that 5.1 lacks): add its file name to `$SmokeTests` in `tools\Test-TestPolicy.ps1`, remove its `#requires` line, add a `Windows PowerShell 5.1 smoke:` step with `shell: powershell` to the smoke job, and list it in the table above.

**Adding a test.** Copy a nearby test, put `#requires -Version 7.0` after its help block, add a step with `shell: pwsh` to `.github/workflows/validate.yml`, and describe it in the README ("Repository contents") and in the list above; `tools\Test-DocsConsistency.ps1` and `tools\Test-TestPolicy.ps1` fail until all of that is done. New tests are PowerShell 7 only.

## Report sections

`report.html` shows one section at a time. `Write-Report` builds a `$sections` list (ID, navigation label, HTML) and from it the navigation bar (`Get-HtmlNav`) and the pages with their Next and Previous links (`Get-HtmlPagedBody`), so a new top-level section needs one entry there, in the position it should have in the navigation, and a `<section class='panel' id='...'>` whose `id` is the same as the entry's ID. Keep every element that an in-page link points to inside such a section, because the script switches to the page that holds the target before it scrolls. A section whose function returns an empty string is left out of both the navigation bar and the pages. Do not hide a page with a `hidden` attribute or a style outside the `html.js` rules: without JavaScript the pages must stay stacked, and printing shows them all.

The Data policies page is the model for a page with its own script. `ConvertTo-PolicyModel` builds one model (policies, the policies that apply to each environment, policy sets, connectors, call-outs) that feeds `Get-HtmlPolicyPage`, `Export-PolicyCsv`, `Get-DocxPolicy` and the three `Add-PptxPolicy*Slide` functions, so the outputs always agree; add data to the model, not to one output. Build the page as real HTML tables and `details` elements that read without JavaScript, put controls that need it in `.jsonly`, and let the script (`Get-PolicyScript`, appended to `Get-ReportJs`) only enhance: it must not build HTML from data (`textContent` and `createElement` only), must not use a hash or a field value as a selector (match a number the page wrote, then call `getElementById`), and must stay one inline script so the Content-Security-Policy hashes keep covering it. Anything a maker can type goes through `ConvertTo-PolicyText` and `Format-Html`, and a long table gets a visible "Showing N of M" and a row limit, never a silent cut. `Write-PolicyCsv` writes the six data policy CSV files line by line (they can have 100,000 rows) with the same quoting, formula protection and `-Redact` handling as `Export-SafeCsv`.

## Word and PowerPoint output

`report.docx` and `report.pptx` are written by `Write-OfficeReport` from the same model as the HTML report (`$m` in `Write-Report`: areas, overall result, roadmap, actions, agents, environments, drift and the findings), so a number is never computed twice. They are built in PowerShell with `System.IO.Compression` and string building, so the script keeps no new dependency: do not add Office, COM, a module, Node, Python or a download. `-Format` (`Get-ReportFormat`) picks the documents, and a failure writing one is caught in `Write-OfficeReport`, recorded as a limitation and never stops the run.

- A new Word section is a function that returns finished paragraph and table XML (`Get-DocxHeading`, `Get-DocxText`, `Get-DocxTable`, `Get-DocxDataTable`) and one entry in the `$plan` list in `Write-DocxReport`; a new slide is a function that builds shapes and calls `Add-PptxSlide` (with speaker notes), and one entry in the `$plan` list in `Write-PptxReport`. A section or slide that throws is replaced by a short notice (Word) or left out (deck) and listed under Limitations.
- Every string goes through `Get-OfficePlain` and `ConvertTo-XmlEscaped` (the builders call them for you), a hyperlink exists only for an address that `Test-OfficeLinkUrl` allows (https on Microsoft Learn or the named related tool), and every part is checked to be well-formed XML before the file is written (`Write-OfficePackage`). Do not add images, embedded objects, macros, external templates or fields other than TOC, PAGE and NUMPAGES.
- Keep part order in the XML as the schemas require (for example `w:pPr` and `w:rPr` children), keep text on slides at 10 pt or larger, keep colors at a 4.5:1 contrast (`$script:OfficeTone` holds the pairs and the test checks them), and cut text with an ellipsis on slides only. A variable name in PowerShell is not case-sensitive, so a local `$w` overwrites a parameter `$W`: use distinct names.
- Open a changed file in Word or PowerPoint before you submit (`.\tools\Test-OfficeReports.ps1 -KeepReportPath C:\Temp\office -OpenInOffice` does it and exports PDF and PNG files for a visual check).

## The checklist file

`PPCS-Checklist.csv` is generated from the framework document (`PowerPlatform_CopilotStudio_Security_Review_v2.docx`), which is the source of truth. Do not edit the CSV by hand. Change the document, run `.\tools\Export-Checklist.ps1`, and commit all of it. The tool also rewrites the compressed copy of the checklist inside `Invoke-PPCSReview.ps1` (the `EMBEDDED CHECKLIST` block, which the script uses when no CSV is found next to it); never edit that block by hand either. The tool is ASCII and US English only, writes UTF-8 with a byte order mark and CRLF, and `.gitattributes` stops Git from rewriting the CSV. If you add a check with a new ID, the ID must exist in the document's checklist, or `tools\Test-Checklist.ps1` fails. That test also fails when the CSV, the built-in copy and the document disagree, and it runs in CI.

## Testing

There is no automated test suite for the checks. The exceptions are `tools\Test-EvidenceOwner.ps1`, which runs the owner-name logic of the evidence tables against made-up Microsoft Graph answers, `tools\Test-ReportPaging.ps1`, which writes reports from made-up findings and checks the page structure of `report.html`, `tools\Test-GovernanceChecks.ps1`, which runs the ten checks added by the governance gap analysis (4.4, 5.1, 6.6, 8.4, 8.5, 8.6, 11.7, 15.1 and 3.9) against made-up answers, `tools\Test-Security.ps1`, which writes reports from hostile made-up data (script tags, event handler attributes, formula-leading cells, next links on other hosts, credentials in URLs) and checks that nothing runs, nothing leaves the machine and nothing leaks, `tools\Test-OfficeReports.ps1`, which writes the Word report and the PowerPoint deck from made-up and hostile data and checks that they are valid, safe, follow `-Format` and `-Redact`, match the HTML report and fit their pages, `tools\Test-DataPolicyPage.ps1`, which checks where each data policy and advanced connector policy applies, that nothing is claimed that was not read, and that the Data policies page, its CSV files and its Word and PowerPoint sections are safe, redacted and consistent, and `tools\Test-ApiFailures.ps1`, which runs the real `Invoke-Api` and `Test-Usage` against made-up refusals (a missing delegated permission, a role failure, an empty body, throttling, secrets in an error body, `-Redact`) and the Copilot Credit usage report flow behind 18.6 (all seven run in CI). Copy the pattern of `Test-GovernanceChecks.ps1` for a new check: shadow `Invoke-WebRequest` with routes that return made-up JSON, so the real `Invoke-Api` parsing runs, and cover a pass, a gap, the Not verified path and the evidence shape. Earlier checks have been run against live tenants (the sample report and several CHANGELOG fixes came from live runs); the Microsoft 365 Copilot checks added in 2.2.0 and the opt-in admin module checks have so far only been exercised against mocked answers. When you change a check, say in the pull request how you tested it (ideally with a real tenant you own) and attach the `api-log.csv` of that run, made with `-Redact` so it holds no tenant details (it still names API paths and error text, so read it before you attach it). To see a report from hostile data in a browser, run `.\tools\Test-Security.ps1 -KeepReportPath C:\Temp\hostile` and open the files under `run-2`.

**Keeping a result in a new script variable.** `-CheckpointPath` saves what the steps keep in memory, listed in `Invoke-PPCSReview.ps1` as `CheckpointAppend` (lists that only grow: findings, the API log, limitations) and `CheckpointState` (everything else a step gathers); the inventory is saved on its own. When a step stores a result in a new `script:` variable, add the variable to `CheckpointState` (or `CheckpointAppend`), or the resumed run loses it: `tools\Test-Checkpoint.ps1` parses the script and fails for every `script:` variable that a function writes and that is neither saved nor on its list of variables that are not results (sign-in, the checklist, what the report writers keep). A value the checkpoint cannot save (a type other than text, numbers, dates, GUIDs, URIs, lists, sets of text, hashtables, ordered dictionaries and custom objects) is refused when it is written, so keep result values to those types.

**Testing the whole review without a tenant.** `tools\Test-EndToEnd.ps1` starts the real `Invoke-PPCSReview.ps1` in separate PowerShell processes against `tools\EndToEndMock.ps1`, a small made-up tenant ("Fabrikam Test Tenant": four environments, three agents, four apps, three flows, a Power Pages site, an Advisor recommendation that answers HTTP 400, a disabled owner) whose answers do not depend on the date or on random numbers. It is the only test that runs `Invoke-Review` as a whole, so a change to how the steps are wired together (a renamed function, a parameter that one step stopped passing, a writer that needs a value another step used to set) fails there as a "Check failed" finding or as a file that disagrees with `run-summary.json`. The mock shadows `Invoke-RestMethod`, `Invoke-WebRequest`, `Start-Sleep`, `Start-Process` and `Get-Module` (so no administration module on your computer is ever tried), answers an unknown path with an empty list, and answers every call with HTTP 403 when `PPCS_E2E_SCENARIO` is `denied`. To cover a new check end to end, add the data it reads to `Get-E2EResourceRows` or `Get-E2EResponse` (keep ages away from the day thresholds the checks use, such as 30, 60, 90, 180 and 365, so the findings never flip with the date), and keep every name, address and ID that must not survive `-Redact` recognizable (they contain "Fabrikam", "Avery", "Blake" or "Casey", or are GUIDs made by `New-E2EGuid`). `-KeepPath C:\Temp\e2e` keeps the run folders so you can open them.

**Testing without a tenant.** Set `PPCS_DOTSOURCE` and dot-source the script to load its functions without starting a review, replace the two functions that reach the network, and call a check directly:

```powershell
$env:PPCS_DOTSOURCE = '1'
. .\Invoke-PPCSReview.ps1
$script:Auth.TenantGuid = '00000000-0000-0000-0000-000000000000'
function Get-AccessTokenFor { param([string]$Resource) 'fake-token' }
function Invoke-WebRequest {
    [CmdletBinding()]
    param([string]$Uri, [string]$Method = 'GET', $Headers, [switch]$UseBasicParsing, $Body, $ContentType)
    $json = if ($Uri -like '*limitedMode') { '{"isEnabledForGroup":false}' } elseif ($Uri -like '*policySettings/*') { '{"value":1}' } else { '{"isEnabledInOrganization":true}' }
    [pscustomobject]@{ StatusCode = 200; Content = $json }
}
Test-M365CopilotSetting
$script:Findings | Select-Object Id, Title, Status
```

To test a failure, throw an exception from the fake `Invoke-WebRequest` that has a `Response.StatusCode` property (a small class made with `Add-Type` works), and replace `Start-Sleep` with an empty function when you test retries. Run the test with PowerShell 7 (and add it to the smoke set only if it covers code that exists for Windows PowerShell 5.1, see "Tests run on PowerShell 7"). It only shows how the script reads the answers you made up, so it does not replace a run against a real tenant.

**Testing the drift report and the executive overview.** The drift report reads earlier run folders (`run-summary.json`, `findings.json`, `environment-profile.csv`, `agent-risk-register.csv` and the evidence files of the tables in `$DriftTables`), so the simplest test is to run the review twice into sibling folders. Without a tenant, dot-source the script as above, fill `$script:Findings` (with `Add-Finding`), `$script:Kpi`, `$script:EnvMap` and `$script:AgentView`, and call `Write-Report -Dir <folder> -Started <date>` once per run into folders under one parent folder, changing a few findings, settings and environments between runs. Set `$script:Auth.TenantGuid` so the runs match as one tenant, and test `-Redact` by setting `$script:Redaction.Active` before a run. Check that the new pages contain none of the real names.

## Contact

Russ Rimmerman, Principal Microsoft Cloud Solution Architect: [russ.rimmerman@microsoft.com](mailto:russ.rimmerman@microsoft.com). This is not an official Microsoft product.
