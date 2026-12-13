# Contributing

This is a personal project, but changes are welcome as issues or pull requests. Please read this first.

## How to propose a change

1. **Start with an issue** for anything bigger than a fix or a wording change. Say what you saw and what you expected, with the script version (the first line the console prints), your PowerShell edition and your operating system. For a first run that failed, use the first-run problem form and attach an `api-log.csv` made with `-Redact`; read it before you attach it, because it still names API paths and error text.
2. **Branch, change, test.** Keep a pull request to one purpose. Run `.\tools\Invoke-AllChecks.ps1` before you open it (PowerShell 7; `-Quick` runs only the documentation checks), or at least the checks below that your change touches, on both PowerShell editions where a check runs on both.
3. **Say how you tested it.** The pull request template asks which `tools\Test-*.ps1` you ran on which edition and, for a change to a check, whether you ran it against a tenant you own.
4. **Keep the docs in step.** A change that a user can see needs its documentation in the same pull request: the README or a page under `docs\`, `docs\checks.md` and `docs\check-reference.csv` for a check (then run `.\tools\Export-CheckTable.ps1`), and a bullet in `CHANGELOG.md`. See "Adding a check" for the full list, including the version.

The ground rules below are binding: a pull request that breaks one will be asked to change.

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
- **One voice on the console.** Every console line goes through the console layer (`Write-UiLine` and the functions around it), carries counts, times and the script's own words and never a name, an address or a token, and uses one vocabulary (Not verified, never Unavailable). The rules are under Console output conventions below, and `tools\Test-ConsoleExperience.ps1` enforces them.
- **Keep the per-cell code cheap.** `Export-SafeCsv`, `ConvertTo-CellText` and `Format-HtmlTable` run for every cell of every table and evidence file, which is millions of times for a large tenant, and a PowerShell function call costs far more than the work in it. They send a cell to a helper (`ConvertTo-IsoText`, `Resolve-OwnerLabel`, `ConvertTo-SafeCsvCell`, `Format-Html`) only when the cell can have the shape the helper changes, and decide per column once, not per cell. If you teach a helper a new shape, change the test in front of its call in the same way and extend the corpus in `tools\Test-OutputFastPaths.ps1`, which keeps the original code as a reference and fails when the output differs by a single byte.

## Script encoding

`Invoke-PPCSReview.ps1` must be UTF-8 **with a byte order mark**, **CRLF** line endings and **ASCII-only** text. That is what lets it parse in both PowerShell 7 and Windows PowerShell 5.1. `.gitattributes` stops Git from rewriting it. Use `-` instead of an em dash and straight quotes.

## Adding a check

1. **Write the check** in a function and add it to the plan in `Invoke-Review` with `Add-ReviewStep '<Sentence-case label>' '<ID of the finding to raise if it fails>' { <call> }`, so one failure cannot stop the run and the console numbers it (`[n/N]`, with its findings, Not verified count and time). Raise findings with `Add-Finding` (or `Add-Unavailable` when a call failed). Give each one the framework ID, a short title, status, severity, confidence, value, detail, and a `-Recommendation` when there is something to do.
2. **Add a Why rule** to `$WhyRules` in `Get-WhyText`. Rules are first match wins, so put a title-specific rule before the generic rule for the same ID.
3. **Add a Learn rule** to `$LearnRules` in `Get-LearnLinks`, with the same ordering rule. Use real `learn.microsoft.com` pages and confirm each URL returns HTTP 200 at that address (a page that has moved redirects, so use the new address).
4. **Add an owner rule** to `$OwnerRules` in `Get-OwnerRoute`: the role best placed to fix it and an effort level (Quick win, Policy or process change, Project), with the same ordering rule. A finding with no rule falls back to its area's default owner. A new role must also be added to `$OwnerRoles`, which builds the Owner filter in the report.
5. **Update the check entries**: add an entry to `docs\checks.md` under the right area (a bullet that starts with the ID, then the check title, how it is rated, Do and Why, Learn links). Keep the Do, Why and Learn text identical to the script. `tools\Test-ReadmeCoverage.ps1` skips a finding whose ID or title is built from a variable (for example a table-driven check), so check those entries by hand. If the check is the first to cover a checklist item (a new ID, or an ID listed in `-AlsoCovers`), update the item count under "What you get" in the README.
6. **Add the check to the table.** Add one row to `docs\check-reference.csv` (`Id`, `Check`, `Evaluates`, `Recommended`): `Check` must match the entry title exactly, `Evaluates` says briefly what the check reads and tests, and `Recommended` is the setting that passes (use `N/A (informational)` when there is none, and `Recommended (optional)` for hardening each customer decides on). Then run `.\tools\Export-CheckTable.ps1`, which rewrites `docs\check-reference.md` (area from the `docs\checks.md` heading, Learn more links from the entry's first two Learn links), the check summary in `README.md` (one row per area) and the counts that the docs quote (`<!--n:checks-->178<!--/n-->`: the checks, the areas and the checklist items). Never edit those generated tables or counts by hand.
7. **Update `CHANGELOG.md`** and bump `$ScriptVersion` for a user-visible change.
8. **Drift report (optional).** A governance KPI needs nothing: it is added to `$script:Kpi` and shows in the KPI trend of the drift report, and `$KpiRules` says which direction is an improvement. A finding whose evidence is a configuration table (settings, policies, role members) shows up in the drift report when you add it to `$DriftTables` (finding ID, a title regular expression and the key columns that identify a row). Use a table whose columns are stable between runs; columns that change with use (counts of runs, last-modified dates) make every row look changed.
9. **Evidence of owned resources.** An evidence table whose rows are agents, flows or apps (an `Agent`, `Flow` or `App` column next to `Environment`) or that has an `Owner` column of account IDs gets the owner's friendly name from `Add-EvidenceOwner` when the report is written, so do not build the name into the check. Keep the rows plain (`Agent`, `Environment`, then your columns), keep an owner out of evidence that is not a list of owned resources, and never write `Owner` or `OwnerId` yourself on a table that `Add-EvidenceOwner` will handle. If the lookup needs accounts that Test-Owners does not read (for example the creator of an environment), the evidence needs a `CreatedById` column and `Resolve-EvidenceOwnerName` reads them in the same batched call.

## Console output conventions

One small layer in `Invoke-PPCSReview.ps1` (the "console output" section: `Write-UiLine` and the functions around it) owns what the console shows, so a run speaks with one voice. Follow it when you add a line.

- **Go through the layer.** Only `Write-UiLine` calls `Write-Host`; `tools\Test-ConsoleExperience.ps1` checks the syntax tree. Use `Write-StepNote` (or `Write-UiNote`) for a note under a step, `Write-UiWarn` for a warning (it stays on the warning stream and is shown with `-Quiet`), `Write-UiSection` for a heading and `Write-UiBlock` for a label with wrapped text. The step line itself (`[n/N] Label ... k findings, m not verified, time`, then one line with the counts and causes of any failed call) is printed by `Invoke-Step` for every `Add-ReviewStep` entry; do not print your own.
- **Counts, times and the script's own words, never data.** A console line never holds the name of an environment, an agent, an app, a flow or a person, an address or a token. The account you signed in as and your own output folder are the only exceptions. Say how many and why, and point to the report or `api-log.csv` for which.
- **One vocabulary, plain words.** Say Not verified (never Unavailable, which is only the internal status name), gaps, findings and steps. Write plurals out with `Format-Count` or `Get-PluralNoun` ("1 finding", "3 findings"), never "finding(s)". Step labels are short sentence-case phrases ("Copilot credit controls"). US English, ASCII only.
- **Three modes.** A person at a terminal gets color. A log, a CI run (`CI`, `TF_BUILD` or `GITHUB_ACTIONS` set), redirected output and a host started with `-NonInteractive` get plain lines (no color codes, warnings included) and are never asked a question: `Confirm-UiContinue` is the only prompt, and it answers yes when nobody can answer, so the outcome is labeled instead (NOT RELIABLE, INCOMPLETE). `-Quiet` shows only warnings, errors, the sign-in steps and the RESULT and Gate lines: pass `-Always` to `Write-UiLine` or `Write-UiNote` only for a line that a person would be stuck without.
- **100 columns.** Wrap with `Format-UiWrap` (a word is never cut) and shorten a text only at the end of a sentence (`Get-UiSentence`), never in the middle of one.
- **An error has three parts.** For a mistake in an input, `throw (ConvertTo-UserError '<what is wrong>' '<what to do>')`. The top-level handler (`Invoke-ReviewGuarded`) prints `ERROR`, `Try` and `Details` and exits with 1, and for an unexpected error it writes the call stack to `PPCS-error.log`, never to the console. Never print a token, a secret or a raw response body (`Protect-ErrorText` and `Get-HttpErrorText` keep them out).
- **The outcome is one of four words.** OK, INCOMPLETE, FAILED or NOT RELIABLE (`Get-RunOutcome`). It labels the run and never changes a score, a finding, a file or an exit code; only `-FailOn` sets an exit code.

## Checks to run before a pull request

These also run in CI (`.github/workflows/validate.yml`) on every push and pull request. To run everything below in one go, use `.\tools\Invoke-AllChecks.ps1` (PowerShell 7). It does both parses, the lint (when PSScriptAnalyzer is installed), the check tables and every `tools\Test-*.ps1` (add `-WindowsPowerShell` to run the tests on Windows PowerShell 5.1 as well, `-Only` to pick some, `-Quick` for the documentation checks only) and ends with a summary table and a non-zero exit code when anything failed.

```powershell
# 1. Parse on both PowerShell editions
foreach ($exe in 'pwsh', 'powershell') {
    & $exe -NoProfile -Command "`$e = `$null; [void][System.Management.Automation.Language.Parser]::ParseFile('.\Invoke-PPCSReview.ps1', [ref]`$null, [ref]`$e); `$e.Count"
}

# 2. Lint: 0 errors expected; do not add warnings
Invoke-ScriptAnalyzer -Path .\Invoke-PPCSReview.ps1 -Severity Error, Warning

# 3. Every finding in the script has an entry in docs\checks.md
.\tools\Test-ReadmeCoverage.ps1

# 4. The check tables (docs\check-reference.md), the check summary in README.md and the counts the docs quote are current; add -CheckLinks to also request every Learn link
.\tools\Export-CheckTable.ps1 -Check

# 5. The checklist is present, matches the framework document and covers every check ID the script reports and every ID in the check reference
.\tools\Test-Checklist.ps1

# 6. Evidence tables of owned resources show the owner's friendly name (runs without a tenant)
.\tools\Test-EvidenceOwner.ps1

# 7. Each report section is its own page in one of five navigation groups, with Next and Previous links in navigation order, a skip link, and a stylesheet without side stripes or text under 13 px (runs without a tenant)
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

# 18. Retry-After, request IDs and Location headers are read from real HTTP responses on both editions (a server on the loopback address; no tenant)
.\tools\Test-ResponseHeaders.ps1

# 19. Evidence CSV files and report tables take the fast path for plain cells and write exactly what the reference code wrote, and the report helpers encode every text (no tenant)
.\tools\Test-OutputFastPaths.ps1

# 20. Not verified findings are grouped by cause with one action each, in the console, both appendices and run-summary.json (no tenant)
.\tools\Test-CoverageGaps.ps1

# 21. The -FailOn exit code gate counts the right findings and the real script exits with 0, 2 or 3 (no tenant)
.\tools\Test-RunGate.ps1

# 22. The long per-environment steps print their progress, stay quiet when fast and print no name, address or token (no tenant)
.\tools\Test-StepProgress.ps1

# 23. Every environment is scanned by default, a scan limit that bites is reported everywhere and never changes the exit code, and the drift report notes a change in coverage (no tenant)
.\tools\Test-EnvironmentCoverage.ps1

# 24. The console speaks with one voice, fails with a cause and an action, saves what a stopped run found and keeps its modes apart; runs the real script against a mocked network (PowerShell 7 only, no tenant)
.\tools\Test-ConsoleExperience.ps1

# 25. The Summary leads with the verdict, dates that matter and decisions, says what each number is out of, and the Word report and the deck say the same; hostile text, -Redact, no-drift, first-run, not-rated, not-reliable, empty and large cases (PowerShell 7 only, no tenant)
.\tools\Test-SummaryBrief.ps1

# 26. The Estate page, its three CSV files and its Word and PowerPoint sections: makers, assets and connectors counted from made-up inventories, nothing claimed that was not read, hostile text, -Redact, -Format, and a large tenant (5,000 assets, and a streamed 100,000-row CSV file) (PowerShell 7 only, no tenant; add -Full for 100,000 assets)
.\tools\Test-EstatePage.ps1

# 27. The Spend and capacity page, its CSV files and its Word and PowerPoint sections: the real collection steps against a mocked network, the credit report route, nothing claimed that was not read (refused, empty and malformed answers, the two optional reads, the skip switches), hostile text, -Redact and a large tenant (PowerShell 7 only, no tenant; add -Full for 5,000 environments and 200,000 credit report rows)
.\tools\Test-SpendPage.ps1

# 28. The People and access page, its CSV file and its Word and PowerPoint sections, and the Agents and Environments additions: who holds privileged access (the real steps against a mocked network), nothing claimed that was not read, hostile text, -Redact, CSP hashes and a large tenant (PowerShell 7 only, no tenant; add -Full for 100,000 rows)
.\tools\Test-PeoplePage.ps1
```

New functions should use singular nouns and avoid unused parameters so the lint warning count does not grow.

Run these regression checks on both PowerShell editions, except checks 24 to 28, which need PowerShell 7 (check 24 starts PowerShell 7 child processes, so it runs in CI on that edition only). The finding-link check uses the installed Node.js runtime to exercise the generated report JavaScript; Node.js is needed only for this test, never to run a review or write a report.

## Report sections

`report.html` shows one section at a time. `Write-Report` builds a `$sections` list (`Id`, `Label`, `Group`, `Html`) and from it the navigation bar (`Get-HtmlNav`) and the pages with their Next and Previous links (`Get-HtmlPagedBody`), so a new top-level section needs one entry there, in the position it should have in the navigation, and a `<section class='panel' id='...'>` whose `id` is the same as the entry's ID. `Group` is one of the five navigation groups in `$script:NavGroup`: `brief` (Summary, Since last run), `plan` (Start here, Roadmap, Accepted risks), `explore` (Scorecard, Estate, Environments, Agents, Data policies, People and access, Spend and capacity, Usage), `evidence` (All findings, Manual checks) and `method` (Appendix). `Get-HtmlNavBar` takes `@(address, label, group)` items: a group label links to the first page of the group, the pages of the group you are in are the second row, and an address that does not start with `#` (another report file) goes into the Related documents cluster. A page without a group (the executive overview and the drift report scroll as one page) is shown as a flat row of links. The navigation bar is one `<nav class='top'>` that holds no other `<nav>`, and its page links stay plain `<a href='#id'>Label</a>` (the tests and the script read them that way). Keep every element that an in-page link points to inside such a section, because the script switches to the page that holds the target before it scrolls. A section whose function returns an empty string is left out of both the navigation bar and the pages. Do not hide a page with a `hidden` attribute or a style outside the `html.js` rules: without JavaScript the pages must stay stacked, and printing shows them all.

A page whose model is `$null` has no page and no navigation entry: `Get-EstateModel`, `Get-SpendModel` and `Get-PeopleModel` return `$null` when the page has nothing honest to say (no source of it was attempted, or nothing could be read), `Get-HtmlEstate`, `Get-HtmlSpend` and `Get-HtmlPeople` then return an empty string, and the Word and PowerPoint functions of the page (`Get-DocxEstate`, `Add-PptxEstateSlide` and the others) return nothing. Each page has its fixed place in the `$sections` list and in the Word and PowerPoint `$plan` lists, so a new page needs one entry in each.

The report is built from a small design system in `Get-ReportCss` (`Get-InsightCss` and `Get-PolicyCss` only add to it); use it instead of writing a new look. Use the tokens (`--t-xs` to `--t-2xl` for type, `--s-1` to `--s-8` for spacing, `--brand` for the one accent, `--fail`, `--warn`, `--pass`, `--na` and their `-bg` and `-line` variants for meaning), keep every text at `--t-xs` (13 px) or larger, and draw no `border-left`, `border-right` or `border-top` wider than 1px (`tools\Test-ReportPaging.ps1` checks both). A status is a glyph and a word, never a color alone: `Format-StatusChip` (light chip), `Format-StatusText` (plain text, for a header that already has a priority chip) and `Format-SeverityChip`; only a Critical priority is a solid chip. The building blocks are `Format-Tile` (a number with its label and, when a rule judged it, a state word), `Get-HtmlCallout -Kind info|warn|note` (replaces `.note`, `.related` and `.disclaimer`), `Get-HtmlEmpty` (why nothing is shown and what to do next), `Get-HtmlStatusLine` (the one-line key to the status words), `Get-HtmlLedger` (a KPI ledger with label, value, basis and state), `Get-HtmlBand` (the banded maturity scale, a solid muted bar that says Not scored when nothing is scored), `Get-HtmlRegister` (a table with a toolbar, a search box for more than 15 rows and "Showing N of M") and `Get-PluralText` (`1 gap`, `3 gaps`; never write `gap(s)` in the HTML). Parameters named `Html` take markup the caller has already encoded; every other text is encoded inside the helper (`tools\Test-OutputFastPaths.ps1` feeds them hostile text).

Draw a table with `Format-HtmlTable` (or `Get-HtmlRegister`, which wraps it), never by hand. It takes its headers from `$ColumnLabels` (defined just before `Format-HtmlTable`: add a column whose wording a plain rewrite cannot give, such as `Credits30d` = `Credits (30 d)`; any other camel-case name is split into words by `Get-ColumnLabel`), right-aligns a column that holds only numbers, leaves out a column that is empty in at least 90 percent of five or more rows and names it under the table, and writes `Not read` with a reason for an empty cell of a column listed in `-NotRead`. The sticky table header relies on `.tablewrap` not clipping at 1101 px and wider; do not add `overflow` to a parent of a table. `Format-HtmlTable` runs for every cell of every table, so keep its per-cell code cheap and change `Format-HtmlTableReference` in `tools\Test-OutputFastPaths.ps1` with it.

The Data policies page is the model for a page with its own script. `ConvertTo-PolicyModel` builds one model (policies, the policies that apply to each environment, policy sets, connectors, call-outs) that feeds `Get-HtmlPolicyPage`, `Export-PolicyCsv`, `Get-DocxPolicy` and the three `Add-PptxPolicy*Slide` functions, so the outputs always agree; add data to the model, not to one output. Build the page as real HTML tables and `details` elements that read without JavaScript, put controls that need it in `.jsonly`, and let the script (`Get-PolicyScript`, appended to `Get-ReportJs`) only enhance: it must not build HTML from data (`textContent` and `createElement` only), must not use a hash or a field value as a selector (match a number the page wrote, then call `getElementById`), and must stay one inline script so the Content-Security-Policy hashes keep covering it. Anything a maker can type goes through `ConvertTo-PolicyText` and `Format-Html`, and a long table gets a visible "Showing N of M" and a row limit, never a silent cut. `Write-PolicyCsv` writes the six data policy CSV files line by line (they can have 100,000 rows) with the same quoting, formula protection and `-Redact` handling as `Export-SafeCsv`.

The Summary is built from one small model, so the page, the Word report and the deck always agree. `Get-VerdictSentence` is the one sentence that answers how the tenant is doing (the plurals are worked out, and it says Not rated and why when the tenant is not rated or the run is NOT RELIABLE or FAILED), `Get-RunTrustNote` is the one-line note for a run that is not OK (from `$script:RunOutcome`), `Get-ImportantDateRow` lists the dated Microsoft changes in `$ImportantDates` and the expiry of each accepted risk (counted from the run date, never from the clock; a date needs its Microsoft Learn page and the day it was checked, so verify it on Microsoft Learn before you add or change one), `Get-DecisionRow` lists the optional settings of `$DecisionCatalog` (adopted, not adopted, to review or not read; never a gap, never in the score), and `Get-BriefDelta` and `Get-BriefDoor` give the change since the last run and the doors by question. The key numbers come from `$KpiInfo` (group, label, basis, definition), `$KpiRules` (the state rule: judged against the size of the group a number is counted in, and an optional number carries no state) and `$Glossary`, which also fill the Appendix section Terms and numbers. Add an entry to `$KpiInfo` when you add a KPI, and never rename or remove a KPI key (the drift trend matches by name). `Export-BriefFile` writes `important-dates.csv` and `decisions.csv`, and `tools\Test-SummaryBrief.ps1` checks all of it.

The Estate page (`estate`) answers what the tenant holds, who builds it and what it connects to, and it is informational: no finding, no score, no exit code. `ConvertTo-EstateModel` builds one model from what the run already downloaded (apps, flows, agents, Power Pages sites and the connector catalog from the inventory, the owner lookup in `$script:OwnerInfo`, the data policy model and the usage lists) and makes no call; `Get-EstateModel` hands it the script state and adds the one KPI, `Makers`. It feeds `Get-HtmlEstate`, `Export-EstateFile` (`makers.csv`, `asset-register.csv`, `connector-usage.csv`), `Get-DocxEstate` and `Add-PptxEstateSlide`. The asset register can hold 100,000 rows, so an asset is one array of text, `Write-EstateCsv` writes the file line by line (only the columns named in its `-Plain` list skip escaping, so a new column is safe by default) and the page lists the first 500 assets and shows 100 with search. A value the inventory does not return is empty in the model and `Not read` in every output, never `0`; an owner the owner lookup did not cover is `Unknown`, and with no lookup every owner is `Not read`. Names that a maker chose are cut and cleaned by `ConvertTo-PolicyText`, so `Register-EstateRedaction` registers the cleaned text for `-Redact`. The loop over the assets avoids function calls, generic collection methods and `New-Object`, which cost the most per asset in PowerShell; keep it that way.

The Spend and capacity page is the model for a page that only explains data the collection steps already download. `Test-Capacity`, `Test-CreditControls`, `Get-CopilotCreditReport` and `Test-Usage`, `Test-CopilotLicense`, `Add-CopilotPolicyFinding` and `Test-CopilotSpendingPolicy` keep what they read in `$script:Spend` (`Save-SpendEntitlement`, `Save-CreditReport`, `Save-SpendSku` and the other `Save-Spend*` helpers) and change no finding, score or KPI value; `Get-SpendModel` adds it up once and feeds `Get-HtmlSpend`, `Export-SpendFile`, `Get-DocxSpend`, `Add-PptxSpendSlide` and the `Spend` block of `run-summary.json`. It shows credits and capacity units only, never a price, and every number has its basis and a Not read state with the reason and the next step (a refused, empty or malformed answer is never read as zero); when a different route answered (the older entitlement insight instead of the Copilot Credit usage report) the page says so. The two optional reads (`directory/subscriptions` and the environments of a billing policy) use the hosts and sign-ins already in use, are made with `-NoServerRetry` and degrade to Not read. The credit report and the entitlement rows can be hundreds of thousands of rows, so they are added up row by row with arrays and hashtables (`Add-CreditAggregate`) and written line by line (`Write-SpendEntitlementCsv`).

The People and access page is built the same way, from one model that is filled while the checks run. `Test-Entra`, `Test-Dataverse`, `Test-DataverseAccess` and `Test-DataverseApplicationUser` hand every holder of an admin, build or transcript role to `Add-AccessRow` (`Add-EntraAccess` and `Add-ApplicationUserAccess` for the Entra and application user shapes) and what each step read to `Add-AccessSource`; the shared team read (`$script:DvTeams`) supplies the teams, and `Get-PeopleModel` turns all of it into one model (a ledger, the people with the most access, each Entra role, each environment and the register) that feeds `Get-HtmlPeople`, `Export-PeopleFile` (`privileged-access.csv`, written line by line), `Get-DocxPeople`, `Add-PptxPeopleSlide` and the `People` block of `run-summary.json`. It reads structured script state, never the evidence tables or the HTML, and it makes no call of its own. A step that did not run or was refused is Not read, and a count that is only a floor carries a plus sign, never 0; a person is counted once however many places they appear in. Anything that comes from a tenant is cleaned with `ConvertTo-PolicyText` in the model and registered for `-Redact` in `Register-PeopleRedaction`. The Agents and Environments pages add their newer fields as appended columns (`$AgentRiskColumns` and `$EnvProfileColumns`, which drift snapshots read, so only ever append): a field the service did not return is Not reported (agents) or Not read (environments) and is never worked out from another one. The Environments page has three registers because fifteen columns do not fit a page (risk, what each environment holds and audits, who made it and how it is kept), and its Related column links each environment to its row on the Data policies page (`#polenv-N`) and to the checks whose evidence names it. `tools\Test-PeoplePage.ps1` checks all of it.

## Word and PowerPoint output

`report.docx` and `report.pptx` are written by `Write-OfficeReport` from the same model as the HTML report (`$m` in `Write-Report`: areas, overall result, roadmap, actions, agents, environments, drift and the findings), so a number is never computed twice. They are built in PowerShell with `System.IO.Compression` and string building, so the script keeps no new dependency: do not add Office, COM, a module, Node, Python or a download. `-Format` (`Get-ReportFormat`) picks the documents, and a failure writing one is caught in `Write-OfficeReport`, recorded as a limitation and never stops the run.

- A new Word section is a function that returns finished paragraph and table XML (`Get-DocxHeading`, `Get-DocxText`, `Get-DocxTable`, `Get-DocxDataTable`) and one entry in the `$plan` list in `Write-DocxReport`; a new slide is a function that builds shapes and calls `Add-PptxSlide` (with speaker notes), and one entry in the `$plan` list in `Write-PptxReport`. A section or slide that throws is replaced by a short notice (Word) or left out (deck) and listed under Limitations.
- Every string goes through `Get-OfficePlain` and `ConvertTo-XmlEscaped` (the builders call them for you), a hyperlink exists only for an address that `Test-OfficeLinkUrl` allows (https on Microsoft Learn or the named related tool), and every part is checked to be well-formed XML before the file is written (`Write-OfficePackage`). Do not add images, embedded objects, macros, external templates or fields other than TOC, PAGE and NUMPAGES.
- Keep part order in the XML as the schemas require (for example `w:pPr` and `w:rPr` children), keep text on slides at 10 pt or larger, keep colors at a 4.5:1 contrast (`$script:OfficeTone` holds the pairs and the test checks them), and cut text with an ellipsis on slides only. A variable name in PowerShell is not case-sensitive, so a local `$w` overwrites a parameter `$W`: use distinct names.
- Open a changed file in Word or PowerPoint before you submit (`.\tools\Test-OfficeReports.ps1 -KeepReportPath C:\Temp\office -OpenInOffice` does it and exports PDF and PNG files for a visual check).

## The checklist file

`PPCS-Checklist.csv` is generated from the framework document (`PowerPlatform_CopilotStudio_Security_Review_v2.docx`), which is the source of truth. Do not edit the CSV by hand. Change the document, run `.\tools\Export-Checklist.ps1`, and commit all of it. The tool also rewrites the compressed copy of the checklist inside `Invoke-PPCSReview.ps1` (the `EMBEDDED CHECKLIST` block, which the script uses when no CSV is found next to it); never edit that block by hand either. The tool is ASCII and US English only, writes UTF-8 with a byte order mark and CRLF, and `.gitattributes` stops Git from rewriting the CSV. If you add a check with a new ID, the ID must exist in the document's checklist, or `tools\Test-Checklist.ps1` fails. That test also fails when the CSV, the built-in copy and the document disagree, and it runs in CI.

## Testing

The regression tests under `tools\` run without a tenant: they run the real script against made-up answers (a mocked network, hostile names, refusals, throttling) and cover the report and its pages, the Word and PowerPoint files, security and redaction, the API failure paths, the console, the scan limits and the ten checks added by the governance gap analysis. The commands are listed under "Checks to run before a pull request", and they run in CI on every push and pull request. Not every individual check has its own test. `.\tools\Invoke-AllChecks.ps1` runs all of them (and the parses, the lint and the check tables) and ends with a table and a non-zero exit code when anything fails. The tests show how the script reads the answers you made up, not what a real tenant returns, so they do not replace a run against a tenant you own. Copy the pattern of `Test-GovernanceChecks.ps1` for a new check: shadow `Invoke-WebRequest` with routes that return made-up JSON, so the real `Invoke-Api` parsing runs, and cover a pass, a gap, the Not verified path and the evidence shape. Earlier checks have been run against live tenants (the sample report that shipped up to 2.2.x and several CHANGELOG fixes came from live runs); the Microsoft 365 Copilot checks added in 2.2.0 and the opt-in admin module checks have so far only been exercised against mocked answers. When you change a check, say in the pull request how you tested it (ideally with a real tenant you own) and attach the `api-log.csv` of that run, made with `-Redact` so it holds no tenant details (it still names API paths and error text, so read it before you attach it). To see a report from hostile data in a browser, run `.\tools\Test-Security.ps1 -KeepReportPath C:\Temp\hostile` and open the files under `run-2`.

**Testing the console.** `tools\Test-ConsoleExperience.ps1` runs the real script as a whole in separate PowerShell 7 processes against a mocked network (the sign-in endpoints and every API call are answered by a small script it writes to a scratch folder), so it reads what a person or a pipeline would see: the banner, the `[n/N]` step lines, the RESULT and FILES blocks, the friendly errors, the output folder guard, the partial save of a stopped run, `-Quiet`, `-Verbose`, `-Profile` and the gate lines. Pass `-WorkPath <folder>` to keep every run's stdout, stderr and output folder for a look after a failure. When you change a console line, change the matching assertion in that test and in the older tests that pin it (for example `Test-StepProgress.ps1`, `Test-CoverageGaps.ps1` and `Test-EnvironmentCoverage.ps1`).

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

To test a failure, throw an exception from the fake `Invoke-WebRequest` that has a `Response.StatusCode` property (a small class made with `Add-Type` works), and replace `Start-Sleep` with an empty function when you test retries. Run the same test on PowerShell 7 and Windows PowerShell 5.1. It only shows how the script reads the answers you made up, so it does not replace a run against a real tenant.

**Testing the drift report and the executive overview.** The drift report reads earlier run folders (`run-summary.json`, `findings.json`, `environment-profile.csv`, `agent-risk-register.csv` and the evidence files of the tables in `$DriftTables`), so the simplest test is to run the review twice into sibling folders. Without a tenant, dot-source the script as above, fill `$script:Findings` (with `Add-Finding`), `$script:Kpi`, `$script:EnvMap` and `$script:AgentView`, and call `Write-Report -Dir <folder> -Started <date>` once per run into folders under one parent folder, changing a few findings, settings and environments between runs. Set `$script:Auth.TenantGuid` so the runs match as one tenant, and test `-Redact` by setting `$script:Redaction.Active` before a run. Check that the new pages contain none of the real names.

**Looking at a whole report without a tenant.** `.\tools\New-SampleReport.ps1 -OutRoot C:\Temp\sample` (PowerShell 7) writes a complete run for a made-up tenant, with three runs for the drift report, in one to two minutes: every page has data, so you see a change to a page, a table or a file the way a reader will. Add `-Redact` to check that a new page or file goes through the redaction. Its findings come from `docs\check-reference.csv`, and when you add a check without a row in the story of the tool (`Get-SampleStory`), the sample shows it with the default text, so nothing breaks. `docs\sample-report\README.md` describes the sample. The maintainer regenerates `docs\sample-report` for a release, so leave it out of a pull request.

## Contact

Russ Rimmerman, Cloud Solution Architect: [russ.rimmerman@microsoft.com](mailto:russ.rimmerman@microsoft.com). This is not an official Microsoft product.
