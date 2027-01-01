# Changelog

All notable changes to `Invoke-PPCSReview.ps1`. Dates are release dates.

## 2.3.1 - unreleased

### Added

- **Parallel Dataverse reads (`-DataverseParallelism`).** Each Dataverse step can read up to n environments at once (1 to 52, default 1) instead of one after another. The output is identical for every value.

  <details>
  <summary>Details</summary>

  **Same results, faster reads.** `-DataverseParallelism <n>` reads up to n environments at once inside each of the eleven Dataverse steps; the steps themselves still run one after another. At the default 1 nothing changes (same calls, order, console text and files). Above 1, each worker is a separate PowerShell runspace with its own copy of the script: tokens are read on the main thread and renewed there while a step runs, and a worker never signs in, one limiter is shared by the workers of a step, and results are merged into the main state in environment order, so findings, `findings.csv`, `api-log.csv`, `run-summary.json`, access rows and environment facts are the same for every value. Requests stay within Dataverse limits: at most 52 concurrent requests, at most 6,000 request starts per user per 5 minutes, and an HTTP 429 answer with a `Retry-After` from any environment holds back the next request of every worker until that time has passed. The console forecast and coverage lines say `up to N at a time` with the time estimate divided by N; the call count is unchanged. `tools\Test-DataverseParallel.ps1` checks the parameter, the limiter, the orchestrator and parity between parallelism 1 and 4 for every step.

  </details>

### Fixed

- **Reading a property by path in the inventory loops is faster: the script splits each path once instead of on every call.**

  <details>
  <summary>Details</summary>

  **Cached property paths.** `Get-Prop`, which reads a value such as `Nested.Value` or `@odata.nextLink` from an answer, split the path string and replaced `@odata.` placeholders on every call. Almost every path is a literal in the script, and the inventory loops read several paths for each app, flow, agent and environment, so the same strings were split again and again. The split segments are now kept in a dictionary keyed by the path, one entry per distinct path (a few hundred for a full run). The result is unchanged, including `@odata.` names, empty segments, missing keys, null values and every kind of default. `tools\Test-OutputFastPaths.ps1` compares the new function with the previous code for every shape of object and path (1,160 cases) and fails on any difference.

  </details>

- **A Not verified finding whose API call answered HTTP 200 in an unexpected shape no longer tells you to check permissions.**

  <details>
  <summary>Details</summary>

  **Advice that fits the answer.** When a service answered but the script could not read the answer in the shape it expects, the finding correctly showed Not verified, but its recommendation was the generic "Check permissions or endpoint availability". `Get-ApiFailureAdvice` now has its own advice for an HTTP 200 failure: the service answered, so this is not a permission or availability problem; check `api-log.csv` for the call, run the script again later because preview APIs can change, report the answer if it keeps happening, and verify the item manually. Refused calls, server errors and other statuses keep their existing advice. `docs\checks.md` and `tools\Test-ApiFailures.ps1` cover the new case.

  </details>

- **The Appendix's severity and confidence labels no longer split mid-word on narrow screens.**

  <details>
  <summary>Details</summary>

  **Whole-word scoring labels.** The shared legend style allowed breaks anywhere, so the browser could squeeze Severity and Confidence into a very narrow first column. The scoring legend now keeps each label word intact while allowing Risk ratings to wrap between words. Descriptions still wrap freely, and other legend tables are unchanged. The synthetic sample carries the same scoped rule, and `tools\Test-InsightPages.ps1` checks the generated markup and published styles.

  </details>

## 2.3.0 - unreleased

The headlines of this release. The sections below list every change; select **Details** under an entry for its full text.

- **Report redesign.** `report.html`, `executive-overview.html` and `drift-report.html` share one design system (readable type, status chips that show a glyph and the word, plain table headers), and the pages sit under five navigation groups: Brief, Plan, Explore, Evidence and Method. The Summary answers first: the verdict in one sentence, what to fix and who does it, a door for each role, the dates that matter and the decisions that are yours.
- **New pages and data files.** Estate (`makers.csv`, `asset-register.csv`, `connector-usage.csv`), People and access (`privileged-access.csv`) and Spend and capacity (`capacity.csv`, `credit-consumption.csv`, `environment-entitlements.csv`, `licenses.csv`, `billing-policies.csv`), plus `important-dates.csv` and `decisions.csv` from the Summary, and more on the Agents and Environments pages (how each agent is built and shared; who made each environment and how it is kept). They are informational: no finding, score or exit code changes.
- **The objects behind the key numbers.** A key number on the Summary that counts agents, apps, flows, sites or environments now lists them under the number (`Apps, flows and agents with no active owner`, `Published agents that need no sign-in` and 18 more), the Word report has a section for them and `key-number-objects.csv` holds every row. Findings 3.1 and 8.1 list the assets in the default environment. No call is added.
- **Cost, seat and access context.** Three checks read what the Spend and People pages used to list as not read: the assigned Microsoft 365 Copilot seats with no activity (18.9, `-SeatActivityDays`, `-SkipSeatActivity`; Info, a cost to reclaim and not a security gap), last month's Copilot Credits by funding class (15.2, credits only) and who holds Power Platform Owner, Contributor or RBAC Administrator for the whole tenant (2.1, preview; a Warning above 5 principals). `licenses.csv`, `credit-consumption.csv` and `privileged-access.csv` gain columns or rows at the end. What stays unread (how much of each spending policy's limit was used, prices, who an app, flow or agent is shared with by name, custom Dataverse roles, role assignments below the tenant scope) is documented with the reason for each.
- **Console.** A banner, a three-step sign-in, one line per step, a RESULT and a FILES block, errors that say what to do (`ERROR`, `Try`, `Details`), `-Profile Quick|Standard|Deep`, `-Quiet` and `-Force`, progress lines for long steps and the Not verified findings grouped by cause, with what to do first.
- **Pipelines and large tenants.** `-FailOn` exit codes with error annotations, `-ApiTimeoutSec`, `-CheckpointPath` and `-ResumeFrom` to continue an interrupted run, scan limits that cannot be missed, and every environment scanned by default.
- **Unattended sign-in as an application.** `-AuthMethod ClientSecret` and `-AuthMethod Certificate` let a schedule or a pipeline run the review with no person: the secret and the PFX password come from environment variables only, tokens are renewed before they expire, and whatever the application was not given is Not verified with the cause and the fix. See `docs/service-principal.md`.
- **PDF files on request.** `-Format Pdf` prints `report.pdf`, `executive-overview.pdf` and `drift-report.pdf` with an installed Microsoft Edge, Google Chrome or Chromium, for an auditor, an archive or a scheduled run that cannot use the print dialog. It is opt-in: `-Format All` still writes what it always did.
- **Companions for a finished run folder.** `companions/` holds opt-in scripts that the review never starts: a portfolio page that ranks the newest review of many tenants (`Invoke-PPCSPortfolio.ps1`, `docs/portfolio.md`), scheduling and alerting (`Send-PPCSAlert.ps1`, `Register-PPCSSchedule.ps1` and GitHub Actions and Azure DevOps templates, `docs/scheduling.md`) and publishing the open findings to Azure DevOps or Jira without duplicates (`Publish-PPCSWorkItems.ps1`, a dry run unless you add `-Apply`, `docs/trackers.md`).
- **BREAKING: PowerShell 7 or later is required.** Windows PowerShell 5.1 is no longer supported: starting the script there prints how to install PowerShell 7 and ends with exit code 1. Change any scheduled task or pipeline step that starts `powershell.exe` to `pwsh`; nothing else changes. See Removed below.
- **Documentation.** A README that is a front door, a screenshot walkthrough of the whole output for GitHub Pages, the check reference moved to `docs/checks.md`, new troubleshooting, after-the-run, reading-guide and glossary pages (the glossary is generated from the script), a sample report from a made-up tenant, and issue and pull request templates.
- **Tests and CI.** An end-to-end test runs the whole review against a mock tenant, a documentation test keeps counts, titles and file lists true, and every test runs on PowerShell 7 (the one test that starts Windows PowerShell 5.1 proves the refusal).
- **Power Platform 360 coverage.** A review of what the Power Platform 360 sample from Microsoft Power CAT evaluates, with a page that maps every check and rule to this script ([docs/power-platform-360-parity.md](docs/power-platform-360-parity.md)) and seven new findings (15.3, 15.4, 18.1 and 5.8).

Read **Behavior changes** under Changed before you upgrade a scheduled run.

### Added

- **Every key number on the Summary that counts apps, flows, agents, sites or environments now shows the objects behind it and not only the count: `Apps, flows and agents with no active owner` and `Published agents that need no sign-in` (which were only counts) list the apps, flows and agents, under the number, in the Word report and in `key-number-objects.csv`; findings 3.1 and 8.1 list the assets in the default environment.**

  <details>
  <summary>Details</summary>

  **The objects behind the key numbers.** Twenty numbers list their objects in `report.html` (under the number, in the headline numbers and under All numbers): the agents that need no sign-in, are shared with everyone in the tenant or use the builder's access (counted by name and by agent ID), the agents that start from an external trigger, the apps, flows and agents whose owner was deleted or disabled, the environments that are not managed or are in no group, the kinds of group rules in use, the capacity types over their entitlement, the environments that can spend from the shared credit pool, the apps in managed environments, the apps and Power Pages sites Advisor lists (as rows and as distinct objects), the published agents with no credit use and the sampled flows with no runs. Each row has the name, the type, the environment, the owner (or `No owner reported`) and why it is listed, such as `Published 2026-08-12; channels: Demo website` or `Owner account disabled`. The lists are built from what the checks already kept (the agent view, the orphaned assets, the usage lists, the environment map, the Spend model and the evidence of finding 3.7), so no call is added and nothing more is saved in a checkpoint. A list shows its first 100 rows (12 and a Show all button) and says `Showing the first 100 of N`; `key-number-objects.csv` (columns `KeyNumber`, `Listed`, `Type`, `Name`, `Environment`, `Owner`, `Detail`, `OwnerId`, `ObjectId`) holds every row of every list. A number of zero says that nothing was found, a number whose objects were not kept in the run says so instead of drawing an empty list, a list that is not as long as its number says so, and a list says what its source did not cover: an inventory that reached its row cap, the limit of the disabled-owner check, the Dataverse environments that were not scanned for triggers, the flow run sample, and that Advisor covers managed environments only. The ten numbers that count a whole inventory (every environment, agent, app, flow, maker, data policy and accepted risk, and the published, never published and Entra Agent ID parts of the agents) are not repeated: each names the page and the file that list it (and, for the parts of the agents, the column that tells them apart), and Apps and Flows now link to the Estate page. The Word report gains the section **Objects behind the key numbers** (the first 10 rows of each list and the file for the rest). A printed page leaves the lists out, like the definitions. `-Redact` replaces every name in the lists in all formats, and text from the tenant is encoded in the page and the Word report and neutralized in the CSV file. **Findings 3.1 (Default environment hardening, when it is a Warning) and 8.1 (Flows living in the default environment) now list the assets and flows that make the count**, from the inventory the step already read, up to `-EvidenceRowLimit` rows (the finding says when it lists fewer than the count). The score, the other findings and the exit code are unchanged. `tools\Test-KpiObjects.ps1` tests it.

  </details>

- **Links to the independent Agent Governance Navigator where the reader decides who fixes what: the Manual checks governance group, the Roadmap, the README, After the run and the reading guide (a link only: nothing is copied or contacted).**

  <details>
  <summary>Details</summary>

  **Contextual links to a third-party tool.** The report already linked to the [Agent Governance Navigator](https://akadrno.github.io/agent-governance-navigator-site/) by GitHub user akadrno in About, the Agents page and the Appendix. It now also appears where a reader has to decide who is Responsible and Accountable and in which tool or admin center the work is done: under the governance group of **Manual checks** (next to the governance charter and RACI item, linking to its RACI builder), on the **Roadmap** (its "Who governs what?" page), in the README under Owner routing and hand-off, in `docs/after-the-run.md` and in `docs/reading-guide.md`. One helper in the script (`Get-NavigatorNote`) writes the sentence that says what the site is (an independent third-party web tool, not part of this script and not a Microsoft product, nothing fetched from it), and the three addresses it may link to (its home page, `#/who` and `#/governance`) are defined once in `$script:NavigatorPage`. No address holds a query string or anything from the run, and `-Redact` leaves them alone. The Word report and the PowerPoint deck are unchanged. The site has no license published, so nothing of its content is copied, embedded or fetched. `tools\Test-Security.ps1` now checks that every link in the report to the site is one of those addresses with `rel="noopener noreferrer"` and the third-party wording, and that the README and the documents use the same addresses.

  </details>
- **Three findings read licenses and capacity status from the tenant capacity answer the script already requests: licenses in a warning or suspended state, temporary licenses that end within 90 days, and the capacity availability status the service reports (15.3 and 15.4).**

  <details>
  <summary>Details</summary>

  **Licenses and capacity availability (15.3, 15.4).** These come from a review of the Power Platform 360 sample from Microsoft Power CAT against this script ([docs/power-platform-360-parity.md](docs/power-platform-360-parity.md) maps every check and rule it evaluates). They read `GET licensing/tenantCapacity`, which the Dataverse capacity finding already requests, so there is no new call, permission or token. **Licenses in warning or suspended state (15.4)** is a Warning when any license in the answer has units in a warning or suspended state (paid and trial together) or a `capabilityStatus` of Warning or Suspended; it is High when a suspended unit exists and Medium otherwise, and a license that backs several capacity types is counted once by SKU and service plan. **Temporary licenses ending soon (15.4)** is a Warning when a license the service marks as temporary, or the tenant-level temporary license, ends within 90 days (this script's own window). **Capacity availability status reported by the service (15.3)** is a Warning (High) when a capacity type is `NotAvailable`, Info when one is `AvailableByOverflow` and Pass when all are `Available`. The next lifecycle date is not used, because it is also the renewal date of a subscription that renews on its own. When the call fails the license finding is Not verified, and an answer without `tenantCapacities` is reported as not in the documented shape. The existing Dataverse capacity finding (15.3) is unchanged. `tools\Test-PowerPlatform360Parity.ps1` tests them.

  </details>

- **A finding lists the apps and flows that use Premium connectors (15.4), from the connector catalog the inventory already holds.**

  <details>
  <summary>Details</summary>

  **Premium connector use (15.4).** The connector catalog that the script already reads (`microsoft.powerplatformconnector/connectors`, with its documented `tier` field) tells which connectors are Premium, and the inventory tells which connectors each app and flow is built with. **Apps and flows that use Premium connectors** is informational: it counts them, lists them with the default environment first and says which Premium connectors each uses. It is never a gap, because the inventory does not say who runs an app or what license they hold. It adds no call, permission or token, is not raised when the catalog is empty, and does not count custom connectors, which are not in the catalog. Nothing else changed.

  </details>

- **Three informational findings report adoption in the last 30 days, usage recency (Active, Cooling off, Dormant, No usage recorded) and the risk of orphaned assets (18.1 and 5.8), from documented inventory fields and one optional read of the inventory usage table.**

  <details>
  <summary>Details</summary>

  **Adoption, usage recency and orphan risk (18.1, 5.8).** **Adoption in the last 30 days** counts, for apps, flows and agents, how many exist, were created and were last modified in the last 30 days, and how many accounts edited an item; it uses documented inventory fields only. **Usage recency of apps, flows and agents** reads the inventory usage table once (type `microsoft.powerplatformusage/usagerecords`, a resource ID and a last-used date per record, as the Power Platform 360 prompt describes it) and counts items as Active (30 days or less), Cooling off (31 to 90), Dormant (over 90) or No usage recorded. Microsoft Learn does not document that table, so the finding is a heuristic, is never a gap, says so in its Detail, is Not verified when the call is refused or the records are not in the expected shape, and is skipped with `-SkipUsage`. **Orphaned assets by risk** ranks the assets that the orphan findings (5.8, 7.4, 8.1, 9.9) already list: High when used in the last 30 days or an agent is shared with the entire tenant, Medium when used in the last 90 days or an agent is published, Low otherwise, and Not rated when usage was not read. Owners that are system accounts are left out. The script cannot see whether a flow is turned on or an app is shared with everyone, so those signals are not used. The orphan findings keep their Fail rating and are unchanged. The last-use map is saved in the checkpoint, so a resumed run keeps it. No new permission or token is needed.

  </details>

- **`-Format Pdf` prints `report.pdf`, `executive-overview.pdf` and `drift-report.pdf` with an installed Microsoft Edge, Google Chrome or Chromium, and `-BrowserPath`, `-PdfPageSize` and `-PdfTimeoutSec` tune it.**

  <details>
  <summary>Details</summary>

  **PDF files, opt-in.** A review offered HTML, Word and PowerPoint, and a PDF needed a person to choose Save as PDF in the print dialog of a browser, which a scheduled run cannot do, so an auditor or an archive got no file. `-Format` now takes `Pdf`. It is opt-in: `-Format All` still means the HTML pages, the Word report and the deck, so a run without `Pdf` writes exactly what it wrote before and never looks for a browser; `-Format Html,Pdf`, `-Format All,Pdf` and `-Format Pdf` alone work. The script prints the HTML pages with a Chromium-based browser that is already installed (Microsoft Edge, then Google Chrome, then Chromium, in the usual folders of Windows, including the App Paths registry keys, macOS and Linux; `-BrowserPath` names the file instead) and writes `report.pdf` (the whole report, as Print everything prints it), `executive-overview.pdf` and, when `drift-report.html` is written, `drift-report.pdf`. `-PdfPageSize` chooses Letter (the default) or A4, and `-PdfTimeoutSec` how long the browser may take for one file (300 seconds by default; a browser that has not finished is stopped with every process it started). Before the review reads anything the script prints a test page with the browser, so a missing or blocked browser is known in seconds and not at the end of a long run. The browser runs headless and private (`--headless=new --incognito`; a regular profile does not finish printing headless) with a throwaway profile in a temporary folder that is deleted afterwards (the helper processes of a browser can keep a file open for a moment, so the delete is retried, a process that still holds the folder is stopped, and a folder that cannot be deleted is said in a warning), is started with an argument list (never a shell string) that holds nothing from the tenant, and gets flags that stop its background requests, a proxy that refuses every connection and a resolver that finds no host; the pages load nothing from outside anyway, because their Content-Security-Policy allows nothing remote. The page is printed from a copy in which the links to other files of the folder are plain text, so a PDF holds no path of the computer and no link to a file that is not next to it; links to a topic of the page and to Microsoft Learn stay links, and a related-document link names the PDF. The script of the page stays on, so the page prints as Print everything does (each topic on its own sheet, the page numbers, the identity line, the repeating table headers). When a PDF cannot be written (no browser, a browser that fails, a timeout, an empty or broken file) the script prints one warning that says what to do (install Microsoft Edge or Google Chrome, or give `-BrowserPath`), adds a limitation to the reports and to `run-summary.json` (the HTML, Word and PowerPoint files are written once more with it) and carries on: the exit code and the RESULT are what they would be without the problem (only `-FailOn` sets an exit code), and nothing asks a question. `-Format Pdf` alone keeps only the PDF files (the HTML pages are built only to print them and are not kept), and writes the HTML pages instead when no PDF file can be made. With `-Redact` the PDF files are printed from the redacted pages, and the check after writing now reads the text and properties of a PDF through its font tables (a PDF that it cannot read is a warning, never a pass). A PDF is checked before it is moved into place: it starts with `%PDF-`, ends with `%%EOF`, is not tiny and has pages. `run-summary.json` lists the PDF files in `ReportFiles` and `Pdf` in `Parameters.Format`, and the appendix, the FILES block and `-OpenReport` (HTML, Word, PowerPoint, then PDF) know them. A Microsoft Edge that your organization manages can wait for a sign-in or be blocked by a policy in headless mode; the script then tries the next browser and says why. `tools/Test-PdfOutput.ps1` tests all of this with a stand-in browser and, when an installed browser can print, with a real one: it ran with Google Chrome on Windows here, and the Windows runners of CI have Microsoft Edge, which could not be tried on the computer where this was written. The tab completion of `-Format` now filters what you typed (it offered every value). Nothing changes in the findings, scores, CSV columns or exit codes.

  </details>

- **A screenshot walkthrough of the whole output is published from the repository with GitHub Pages (`docs/index.html`), and the README is a shorter front door that no longer prints a sign-in address or code.**

  <details>
  <summary>Details</summary>

  **A screenshot walkthrough for GitHub Pages, and a README that is shorter at the top.** `docs/index.html`, with `docs/assets` and `docs/.nojekyll`, is one plain HTML page with no framework, build step, font, script or image from another site and a Content-Security-Policy that allows only its own files. For each part of a run it says what you are looking at and what to look at first: the console from start to finish, the output folder, every page of the report in navigation order, search and filters, a finding with its evidence and owner, deep links, the four views of the Data policies page, the dark theme, a narrow screen, print and the page without JavaScript, the executive overview and the drift report, the Word report and the PowerPoint deck, excerpts of the CSV and JSON files, a report before and after `-Redact`, and the `-FailOn` exit codes with Getting more coverage. Every picture comes from the made-up sample report (`docs/sample-report`) or from a run of the real script against a mocked network; the sign-in address and the one-time code that the script prints at run time are left out. Turn it on with Settings > Pages > Source: Deploy from a branch, `main`, `/docs`. The README now opens with what the script is for, a screenshot, a three-step quick start, what you get, the access each source needs, the common options, what to do next and where to go when something fails; everything else is still there, under Setup in detail and below. Its console example no longer shows a device sign-in address or an example code (the sign-in step is described in words), and `docs/sample-report/console-run.png`, which showed them, is replaced by `docs/assets/screens/console-*.png`. `tools/Test-PagesSite.ps1` checks the page and the links of the README on PowerShell 7 and runs in CI. The script is unchanged.

  </details>

- **The report prints in black on white, Ctrl+F finds text on every page, each finding copies as a link or as a plain-text ticket, and the keyboard, screen reader, forced-colors and high-contrast behavior is the same on every page.**

  <details>
  <summary>Details</summary>

  **Print, find in page, Copy as ticket, accessibility and a compact hero.** `report.html`, `executive-overview.html` and `drift-report.html` print in black on white with page margins, the page number in the margin, an identity line on every page (customer, short tenant ID, run, script version, Confidential), repeating table headers, and rows, cards and ledger lines that do not split. With JavaScript the header offers **Print this page** (the visible page with every row of its tables) and **Print everything** (every page in navigation order, each on its own sheet, the hero as the cover, the rows each page shows on screen and a note under a table that continues on screen); without JavaScript the browser's own Print prints everything. No table is wider than the sheet any more, so the browser no longer shrinks the whole report to fit one: the whole report now prints in text of 8.5 pt or larger, where it printed in type of about 6 pt (the sample report in `docs/sample-report`, which has 179 findings, is about 112 Letter or 108 A4 pages; it varies with the tenant). Inactive pages are hidden with `hidden="until-found"`, so Ctrl+F in Edge and Chrome searches every page and shows the page that holds a match (other browsers show one page at a time, as before). Every finding has **Copy link** and **Copy as ticket**, and the top fixes on the Summary have **Copy as ticket**: plain text with the ID, title, severity, status, area, why it matters, the action, owner, effort and a link, built in the browser from text already on the page and never sent anywhere. Every copy button says Copied (or Copy failed, with the text selected to copy by hand) and announces it. One 3 px focus ring serves everything focusable, filter chips are toggle buttons (`aria-pressed`), "Showing N of M" and a page change are announced, the current page is marked, the heading of a new page takes focus, `/` goes to the search box of the page and Esc clears it, and forced-colors and `prefers-contrast` are supported. The hero is a kicker, the customer name and one meta line, with the short tenant ID (the full ID is in its tooltip and in print). Nothing changes in the findings, scores, CSV columns or exit codes; `tools/Test-ReportPolish.ps1` tests it (PowerShell 7 and Node.js, in CI).

  </details>

- **A People and access page shows who can administer or change production, and the Agents and Environments pages show more: `privileged-access.csv`, new `agent-risk-register.csv` and `environment-profile.csv` columns at the end, and a `People` block in `run-summary.json`.**

  <details>
  <summary>Details</summary>

  **A People and access page, and more on the Agents and Environments pages.** `report.html`, `report.docx` and `report.pptx` gain a **People and access** page, and `privileged-access.csv` lists who can administer or change production (directly, through a team, as a standing or PIM eligible Entra role, or as an application) from what the Entra and Dataverse checks already read, with no new call and Not read (never 0) for a source that was not read. The Agents page adds how each agent is built and shared, the Environments page splits Assets and Audit into columns, links to Data policies and findings, and adds creator, dates, key management and backups; `agent-risk-register.csv` and `environment-profile.csv` gain columns at the end, `run-summary.json` gains a `People` block, and `tools/Test-PeoplePage.ps1` tests it all (PowerShell 7, in CI).

  </details>

- **The Scorecard is one ranked list with a sort control, the executive overview and the drift report are documents with a verdict, a map of the three files and a print layout of their own, and no page scrolls sideways at 320 px.**

  <details>
  <summary>Details</summary>

  **A ranked Scorecard, two documents that print, and pages that fit a narrow screen.** The Scorecard is one list with a row for each of the 18 areas, lowest score first and an area with no score last: its place on the shared 0 to 100 scale, its score and band, how many checks fail, are partly met, pass, could not be verified or are context only (and how many are accepted risks), the biggest open gap (the first of Fix these first, linked to its finding) and the suggested owner, with the score of each section under the list. With JavaScript a **Sort by** control orders the rows by score, name or area order and announces the order; without it the rows read in rank order. The executive overview and the drift report open with the Summary's verdict band and a title block with the run date and a map of the three documents. The executive overview shows the dates and decisions strips of the Summary and lists its first ten fixes (`Showing 10 of 43 urgent or high-risk fixes; the full list is in the roadmap of the full report`); the drift report opens with its own verdict sentence (`Improving: 2 controls improved or were resolved since 2026-11-08, and none got worse.`) above a ledger of its seven numbers, which replaces the old tile grids. Both have a print layout of their own: the executive overview prints on one Letter page and one A4 page with up to six fixes and on two pages with up to ten (a longer list is cut to ten, and the dates and decisions it leaves out are counted: `Showing 2 of 5 dates`), and the drift report prints its first 15 rows of a long table with a line that says how many of how many (the sample report's drift report is 6 Letter pages, it was 13). An area with no score is a solid muted bar that says Not scored (the hatched pattern is gone), the findings filters, the Environments register and the Appendix tables no longer make the page scroll sideways at 320 px, and the small spacings of the stylesheet sit on the 4 px scale. Scores, findings, severities, finding IDs, CSV columns and exit codes are unchanged. `tools/Test-InsightPages.ps1` tests it on PowerShell 7 and runs in CI.

  </details>

- **A Spend and capacity page shows whether the tenant is close to running out of capacity or credits, where credit use comes from and which license seats sit idle, with `capacity.csv`, `credit-consumption.csv`, `environment-entitlements.csv`, `licenses.csv` and `billing-policies.csv`.**

  <details>
  <summary>Details</summary>

  **A Spend and capacity page.** A new Explore page, a Word section, two PowerPoint slides and `capacity.csv`, `credit-consumption.csv`, `environment-entitlements.csv`, `licenses.csv` and `billing-policies.csv` show whether the tenant is close to running out of capacity or credits, where credit consumption comes from and which license seats sit idle, in credits and capacity units only, with the basis of every number and Not read for anything refused, empty or malformed. It adds up what the checks already download and adds two optional reads (`directory/subscriptions` and the environments of each billing policy) that degrade to Not read. It adds no finding and changes no score; `tools/Test-SpendPage.ps1` tests it on PowerShell 7 in CI.

  </details>

- **Three checks read what the Spend and capacity and People and access pages used to list as not read: the Microsoft 365 Copilot seats with no activity (18.9), last month's Copilot Credits by funding class (15.2) and the Power Platform role-based access control roles held for the whole tenant (2.1).**

  <details>
  <summary>Details</summary>

  **Cost, seat and access context.** **Microsoft 365 Copilot seat activity** (18.9) reads the Microsoft 365 Copilot usage report (`GET /v1.0/copilot/reports/getMicrosoft365CopilotUsageUserDetail(period='D28')`, a CSV file or JSON, delegated `Reports.Read.All` and a Microsoft Entra role that can read usage reports) after the license read has counted the assigned seats, and says how many assigned seats had no activity in the period. A person is active when the last activity is fewer than the period before the report date; the idle seats are the assigned seats minus the people who were active, reported as a lower bound ("at least") because the report also lists people who held a license in the past 180 days and no longer do, and the people with no activity are counted separately and listed in the evidence (a redactable table with the user, display name, last activity and days since). When the tenant's report privacy setting conceals user names, only counts are reported and the finding says so. The result is Info with a "Recommended" action (a cost to reclaim, never a security gap) or Pass, and Not verified, with the exact consent to add and a note that the default sign-in client may lack it, when the call is refused, the report is empty although seats are assigned or its shape is not the documented one. New parameters: `-SeatActivityDays` (7, 28, 90 or 180; default 28) and `-SkipSeatActivity`. The Spend and capacity page gains a seventh number, **Copilot seats idle**, and a **Seats assigned vs active** table (also in Word and the deck), and `licenses.csv` gains five columns at the end (`CopilotActivityDays`, `CopilotPeopleActive`, `CopilotPeopleNoActivity`, `CopilotSeatsIdleAtLeast` and `CopilotActivityNote`; the report is not split by SKU, so each Copilot SKU row holds the same tenant-wide figures). **Copilot Credits used by funding class (Microsoft 365)** (15.2) reads last month's funding usage report (`GET /beta/copilot/costManagement/usageReports/fundingUsageRecords?month=YYYY-MM`, delegated `CopilotCostManagement-Reports.Read.All` or `CopilotCostManagement.Read.All`): prepaid, pay-as-you-go, overage and non-billable credits, on the Spend and capacity page and as rows of `credit-consumption.csv` (`Dimension` is `Funding class (last month)`). It is Info (Low severity when Not verified), credits only, and a class the service did not return is not shown and is never zero. **Power Platform role-based access control: tenant-wide privileged roles** (2.1, preview) reads `authorization/roleAssignments` and `authorization/roleDefinitions` (Power Platform API, api-version 2024-10-01, delegated `Authorization.Read` and the role-based access control permission `Authorization.RoleAssignments.Read` at the tenant scope) and counts the principals that hold Owner, Contributor or RBAC Administrator at the tenant scope, which every environment group and environment inherits: a Warning above 5 principals (this script's threshold; Microsoft publishes none), Info with a "Recommended" action when a group holds one (its members are not read), Pass otherwise, and Not verified (Medium) when the call is refused or malformed. Assignments that come from an Entra or Dataverse role, at a narrower scope, expired or read-only are listed in the evidence and not counted. The holders are on the People and access page and in `privileged-access.csv` (`SourceCheck` 2.1, roles `Power Platform Owner`, `Power Platform Contributor` and `Power Platform RBAC Administrator`); the step also runs with `-SkipEntra` and `-AuthMethod Token`, with the principals shown by ID because their names come from Microsoft Graph. Every new read is a GET made once without server retry (the principal names reuse the Microsoft Graph `getByIds` lookup), and a refusal or an answer in the wrong shape is Not verified or Not read, never "none" or 0. **Still not read, with the reason:** how much of each spending policy's limit was used (no usage report is split by spending policy), prices (no source the review reads returns one; the Cost Management API says it returns no currency, invoice, price or settlement amounts), who an app, flow or agent is shared with by name (the reads return only the numbers of users and groups; the names are one administration PowerShell read for each app or flow), custom Dataverse roles that carry administrator or maker privileges (Microsoft publishes no list of those privileges), Power Platform role assignments at an environment group or environment scope (Microsoft documents a preview search and a list for each scope; the script does not call them yet) and Azure role-based access control (Azure, not Power Platform). The README, `docs/checks.md`, the reading guide, the glossary, the troubleshooting page and `docs/security.md` are updated, and no earlier column, file or check changes meaning. `tools/Test-CostAccessContext.ps1` tests the three reads (valid and invalid shapes, concealed names, an empty tenant, refused calls, paging, call counts, `-Redact` and hostile names) on PowerShell 7 in CI, and the mock tenant answers them too.

  </details>
- **An optional companion publishes the open findings to Azure DevOps or Jira and keeps them in step: it creates, updates, closes and reopens work items without duplicates (`companions\Publish-PPCSWorkItems.ps1`, a dry run unless you add `-Apply`).**

  <details>
  <summary>Details</summary>

  **Publish the findings to Azure DevOps or Jira.** The CSV hand-off (`workitems-azure-devops.csv`, `workitems-jira.csv`) needs a person to import it, and imported every month it creates the same work items again and never closes the ones that were fixed. `companions\Publish-PPCSWorkItems.ps1` (PowerShell 7) does that job itself. It reads `findings.json` of a run folder (or the latest run in a folder that holds several, the layout of a scheduled review) and publishes the open findings, in the same priority order and with the same roll-up as the CSV files, to Azure DevOps (REST API 7.1: a WIQL query, JSON Patch, the states of the work item type) with `-Target AzureDevOps`, or to Jira Cloud (REST API v3, Atlassian Document Format, the `search/jql` endpoint) and Jira Data Center or Server (REST API v2, wiki markup) with `-Target Jira`. Every item it creates carries the tag or label `ppcs-governance` and a stable key, `ppcs-key-<tenant>-<check>-<title hash>`; on a rerun it finds its items by that key, writes nothing when nothing changed, updates a changed severity or text, closes an item whose finding passed, was accepted, was rolled up or is gone from a complete run (the closed state is discovered: the Completed state category in Azure DevOps, a transition to the Done category in Jira, or `-ClosedState`), and reopens a regression with a comment instead of creating a second item. It never deletes anything and never changes an item that does not carry its tags. **A dry run is the default**: the plan lists the counts of create, update, close, reopen and unchanged and one line per item, and a read call is made only when a credential is set; `-Apply` writes, `-MaxChanges` (default 100) stops a larger plan before the first write, and `-WhatIf` and `-Confirm` work. `-MinimumSeverity` (default High) and `-IncludeWarning` set the scope, `-ReportUrl` links every item to the report, `-Assign` maps an owner role to a user or a team, `-TenantKey` keeps tenants apart (also for a `-Redact` run folder) and `-ResultPath` records what was done. Credentials come from environment variables only (`PPCS_ADO_PAT` or `PPCS_ADO_TOKEN`; `PPCS_JIRA_USER` with `PPCS_JIRA_TOKEN`; `PPCS_JIRA_PAT`), go only to the host you name over https, a redirect is never followed, 429 and 503 are retried after Retry-After, and a secret is never printed. The text of a finding can come from a maker, so it is HTML-encoded for Azure DevOps, built from Atlassian Document Format nodes for Jira Cloud, escaped for Jira wiki markup, cut at the end of a sentence when it is too long, and linked only to Microsoft Learn and `-ReportUrl`. It is a companion: the review never starts it, `Invoke-PPCSReview.ps1` is unchanged and the CSV hand-off is unchanged. `docs/trackers.md` has the setup with a least-privilege token for each target, the key scheme, running it after a scheduled review, how to clean up after the wrong project and what is not verified: it was tested against mock servers only and has **not** been run against a live Azure DevOps organization, Jira Cloud site or Jira Data Center server. `tools/Test-WorkItemPublisher.ps1` runs it against mock servers on the loopback address (and against deliberately broken copies of the script, which it must notice) on PowerShell 7 in CI, and `tools/Invoke-AllChecks.ps1` now also parses and lints the scripts in `companions\`.

  </details>
- **The Summary answers first: the verdict in one sentence, what to fix and who does it, the dates that matter and the decisions that are yours, with every number saying what it is out of.**

  <details>
  <summary>Details</summary>

  **The Summary answers first.** The first page of `report.html` opens with one sentence that says how the tenant is doing (`Critical risk: 13 urgent fixes cannot wait, 3 of them are quick wins.`, or `Not rated:` with the reason when too few checks returned a result or the run is NOT RELIABLE or FAILED) beside the maturity scale and the change since the last run, then three columns (how are we doing, what do I do, who does it), a door for each reader's question, **Dates that matter** (Microsoft's dated changes for unmanaged developer environments, Dataverse for Teams and the data export preview, each with its Microsoft Learn page and the day it was checked, counted from the run date, with how many of your environments each one hits and the expiry of each accepted risk), **Decisions for you** (about 35 optional settings the review already reads, as adopted, not adopted, to review or not read; information only, never in the score or the fix lists), a ledger of key numbers that says what each number is out of (published agents, the capacity type with used and total, Advisor apps out of the apps in managed environments; state words come from rate-aware rules and Managed Environments carries none) and folded What is working, What we could not see and Scope and confidence. The executive overview, the Word report and the deck use the same verdict, trust note (the run outcome replaces the old Provisional wording), dates, decisions and numbers; Word gains Dates that matter and Decisions for you sections, the deck two slides, and the Appendix of the HTML and Word reports **Terms and numbers** (every number and about 45 terms in plain words). New files: `important-dates.csv` and `decisions.csv`. `run-summary.json` keeps every KPI key and adds `Agents (published)`, `Agents (not published)`, `Unauthenticated agents (published)`, `Agents shared with entire tenant (published)`, `Agents using maker credentials (by agent ID)`, `Highest capacity use: type`, `used`, `total`, `unit` and `over entitlement`, `Unused apps (distinct, Advisor 60d)`, `Sites without traffic (distinct, 30d)` and `Apps in managed environments`. Scores, findings, severities, finding IDs, the exit code and every earlier column are unchanged. `tools/Test-SummaryBrief.ps1` tests it on PowerShell 7 and runs in CI.

  </details>
- **An Estate page shows what you have, who builds it and what it connects to, with `makers.csv`, `asset-register.csv` and `connector-usage.csv`.**

  <details>
  <summary>Details</summary>

  **An Estate page: what you have, who builds it and what it connects to.** The page, a Word section and a slide count the apps, flows, agents and Power Pages sites the run already read, their makers and the connectors they use, and `makers.csv`, `asset-register.csv` (every asset) and `connector-usage.csv` hold the full lists. It adds one `Makers` KPI (distinct owners of an asset) and no finding, score or call (the connector catalog read now also asks for the release stage, in the same call), and anything the inventory or the owner lookup did not return says Not read, never 0. `tools/Test-EstatePage.ps1` checks it, including a 5,000-asset tenant and a streamed 100,000-row CSV file, on PowerShell 7 in CI.

  </details>

- **The console reads like one voice: a banner, a three-step sign-in, one line per step, and a RESULT and a FILES block.**

  <details>
  <summary>Details</summary>

  **A console that reads like one voice.** The run opens with a banner and a three-step sign-in block that ends with `Signed in as ...` and the tenant, prints one `[n/N] <step> ... <findings>, <not verified>, <time>` line per step (with the counts and causes of any failed call), and ends with a RESULT block (OK, INCOMPLETE, FAILED or NOT RELIABLE, the three most urgent gaps, what could not be verified and what to do) and a FILES block with relative names, `report.html` first. Lines hold counts and time only, never a name, an address or a token, and one vocabulary (Not verified, never Unavailable). The script has one console layer (`Write-UiLine` and its helpers), plain lines in a log or CI (also for warnings) and never a question there, and `-Quiet` for only warnings, errors, the sign-in steps and the result. Findings, scores, files and exit codes are unchanged.

  </details>
- **A refused or empty inventory now explains the role, PIM and tenant problem and asks before going on, and a run with no usable data says NOT RELIABLE or FAILED instead of showing a plausible score.**

  <details>
  <summary>Details</summary>

  **Fail fast on bad access.** An inventory that is refused (HTTP 401 or 403) or empty prints the role, PIM and wrong-tenant guidance (a rejected token and a missing role get different advice), asks `Continue anyway? [y/N]` at a terminal and goes on in a pipeline, and the result says NOT RELIABLE; an empty inventory is a Provisional reason of its own (no score changes). A run in which most calls failed says FAILED with the check-your-connection advice and no score. `run-summary.json` gains `Outcome` (`Class`, `Reasons`), `Parameters.Profile` and `Gate.Findings`.

  </details>
- **Sign-in, parameter and path mistakes print the cause and what to do (`ERROR`, `Try`, `Details`), and a stopped run keeps what it found in a `partial` folder.**

  <details>
  <summary>Details</summary>

  **Friendly errors and a safe stop.** A failed or declined sign-in, a bad `-TenantId`, `-ClientId`, token or path now prints `ERROR`, `Try` and `Details` instead of a stack and exits with 1 as before (the stack of an unexpected error goes to `PPCS-error.log`). After Ctrl+C or an error that stops a run with findings, `partial\` keeps `api-log.csv`, `findings-partial.json` and `INCOMPLETE.txt` (redacted with `-Redact`, nothing when the redaction cannot be prepared).

  </details>
- **`-Profile Quick|Standard|Deep`, `-Quiet` and `-Force` give a quick first look, a short log for pipelines and a guard against reusing an output folder by mistake.**

  <details>
  <summary>Details</summary>

  **`-Profile Quick|Standard|Deep`, `-Quiet` and `-Force`.** `Quick` skips the Dataverse, deep scan, usage and hand-off steps and writes HTML only (a parameter you give always wins), `Deep` adds `-UseAdminModules` and `-EvidenceRowLimit 2000`. A non-empty `-OutputPath` is refused (`The output folder already contains N files ...`) unless `-Force` is given.

  </details>
- **A failed `-FailOn` gate now names the five most urgent gaps and writes GitHub Actions and Azure DevOps error annotations.**

  <details>
  <summary>Details</summary>

  **Pipeline output.** The gate line is followed by the five most urgent gaps, with `::error` (GitHub Actions) or `##vso[task.logissue]` (Azure DevOps) lines when those run the script. `tools/Test-ConsoleExperience.ps1` runs the real script against a mocked network and checks all of the above on PowerShell 7 in CI.

  </details>
- **Long per-environment steps print a progress line every 15 seconds, so a large tenant no longer looks hung.**

  <details>
  <summary>Details</summary>

  **Progress lines for the long per-environment steps.** The environment settings, Managed Environment settings, Copilot credit controls, flow run, app sharing and all eleven Dataverse steps (Dataverse, environment security settings, access review, teams, business units and column security, agent author roles, application users, service endpoints and variables, agent topics and knowledge, agent access control, flow definitions) read one environment or resource after another and printed nothing between `Checking: <step>` and the next step, which in a large tenant is minutes of silence; only the Advisor, throttling, Copilot Credit report and Office steps had progress. Each of these loops now prints `Dataverse teams: 6 of 10 environment(s) done, 1m 05s elapsed...` whenever 15 seconds have passed since the step started or since its last line (a fast step stays quiet), and an inventory query with more than one page prints `Inventory: apps: 2000 row(s) read so far, 12 s elapsed...` after each page. The lines hold counts and time only, never an environment name, an address or a token, and they are information messages like the existing ones. Findings, scores, files and the calls the script makes are unchanged. `tools/Test-StepProgress.ps1` tests the helpers, finds every per-environment loop in the script's syntax tree so a new one written without progress is caught, runs the real steps against empty answers and checks the lines, the quiet default and that nothing sensitive is printed, on both PowerShell editions, and runs in CI.

  </details>
- **`-FailOn` sets the exit code for pipelines: 2 for an open gap at that level, 3 when the tenant could not be rated, 0 otherwise.**

  <details>
  <summary>Details</summary>

  **`-FailOn` and exit codes for scheduled runs and pipelines.** The script ended with exit code 0 whatever it found, so a pipeline step could not tell a clean tenant from one with Critical gaps, and nothing documented the exit code. `-FailOn None|Critical|High|Medium|Low` (default `None`, which changes nothing) sets it: **2** when the run found at least one open gap (a Fail or Warning that is not an accepted risk) at that severity or higher (`High` also counts Critical), **3** when it found none but could not rate the tenant (fewer than 10 scored checks, so "no gaps" would mean nothing; 2 wins over 3), **0** otherwise, and 1 stays PowerShell's result for an unhandled error. Not verified findings never fail the gate on their own. Every report and data file is written before the script exits; the console prints one line (`Gate (-FailOn High): FAILED. 3 open gap(s) at High or higher (1 Critical, 2 High). Exit code 2.`), `run-summary.json` gains a `Gate` block (`FailOn`, `Enabled`, `Passed`, `ExitCode`, `OpenGaps`, the count per severity, `Reason`) and `Parameters.FailOn`, and the Run parameters table of the HTML and Word appendix shows the gate. An invalid level is refused before sign-in, like `-Format`. The README gains "Running in a pipeline" (the exit codes and how to read them). The sign-in is unchanged by this entry: an unattended run uses an `Az.Accounts` session or a token for a user (an application can sign in too: see the unattended sign-in entry below). `tools/Test-RunGate.ps1` tests what counts at every level, the codes, the real exit code of a separate PowerShell process, the refusal of an invalid level and `run-summary.json`, on both editions, and runs in CI.

  </details>
- **`-AuthMethod ClientSecret` and `-AuthMethod Certificate` sign in as an application, so a scheduled run or a pipeline needs no person.**

  <details>
  <summary>Details</summary>

  **Unattended sign-in as an application (service principal).** The README said that service principal sign-in is not supported, so a scheduled run or a pipeline needed a person's device code, or an `Az.Accounts` session or token that a person had obtained. The new `-AuthMethod ClientSecret` and `-AuthMethod Certificate` sign in with the OAuth client credentials flow, with nobody at the keyboard. `-TenantId` (a domain or an ID; `organizations`, `common` and `consumers` are refused) and `-ClientId` (your own app registration: the default public client cannot sign in with a secret or a certificate) are required. The secret is read from the environment variable `PPCS_CLIENT_SECRET` only, and a certificate is given with the new `-CertificateThumbprint` (looked up in `Cert:\CurrentUser\My`, then `Cert:\LocalMachine\My`) or `-CertificatePath` (a PFX file, whose password is read from `PPCS_CERTIFICATE_PASSWORD` only). Everything that can be checked is checked before any call: a missing or default `-ClientId`, a missing `-TenantId`, two certificate sources or none, a missing secret, and a certificate that cannot be opened, has no RSA private key or is outside its validity period each end in an `ERROR` with the cause and what to do (a certificate that expires within 30 days only warns). The certificate signs a short client assertion for each request (header `alg` PS256, `typ` and `x5t#S256`; claims `aud`, `exp`, `iss`, `jti`, `nbf`, `sub` and `iat`; valid for ten minutes), as Microsoft Learn describes. This flow has no refresh token, so the script asks for a new token for a resource when its token is within five minutes of its end (each resource has its own), and a resource whose request failed is named once, with its `AADSTS` code, and not asked again for a minute. The common sign-in errors have a cause and an action of their own (`AADSTS7000215`, `7000222`, `700027`, `50012`, `700024`, `700025`, `7000112` and `500011`; the messages for `90002` and `700016` say which method is in use), and a token request that fails during the run says what to do for `AADSTS700024` and `AADSTS50196`.

  **An application reads only what it was given, and the run says so.** The Power Platform API gives a service principal access through a Power Platform role (the Power Platform reader role, role-based access control, preview) and takes no application permissions; Microsoft Graph needs application permissions with admin consent; each Dataverse environment needs an application user. Whatever is missing is Not verified with that cause and fix: in the console, in **Appendix > Getting more coverage**, in the Limitations (a new line under Authentication), in the permission advice and in the "What this page read" table of the Spend and capacity page, which now say application permission, role or application user instead of delegated permission. Three things are Not verified by design: the Copilot Cloud Policy settings and limited mode in Teams meetings (Microsoft Learn lists no application permission for them; they are a group of their own in the coverage list), the Copilot Credit usage report (not requested: its API accepts a signed-in user only), and the tenant settings, tenant isolation, data policies and Managed Environment settings, which come from the BAP API, where an application is accepted only after a registration that gives it Power Platform Administrator permissions (not read-only), so the script never asks for it. `-UseAdminModules` is refused with these methods (a module signs in as a person), and `-Profile Deep` does not turn it on for them.

  **Who ran it.** The console says `Signed in as application <client ID>`; the cover pages of the HTML, Word and PowerPoint documents, the executive overview, the drift report, the document properties and `RunBy` in `run-summary.json` name the application; `run-summary.json` gains `Parameters.ClientId` and `Parameters.AppOnly` (`Parameters.AuthMethod` can now be `ClientSecret` or `Certificate`); the Run parameters table shows the method with the application; `-Redact` replaces the application ID; and a checkpoint is tied to `-ClientId` as well. `-AuthMethod Az` with a session that is signed in as a service principal, and `-AuthMethod Token` with an app-only token, are recognized from the token's claims (no user, no `scp` claim, an `appid` or `azp`) and handled as an app-only run. An app-only `-AuthMethod Az` run (an `azure/login` or Azure Pipelines session, or a managed identity) asks for the Microsoft Graph token and the token of each Dataverse environment right after the inventory, before the first check, because a session that was signed in with a federated token can get a new token only for a short time (Microsoft Learn: it times out, and in Azure Pipelines a new token request fails after about 10 minutes).

  **The credential stays in memory.** The secret and the PFX password are removed from every error text by `Protect-ErrorText` and appear in no console line, `api-log.csv`, `run-summary.json`, checkpoint, `partial\` file or `PPCS-error.log`; the signed assertion is made for each request and not kept; and the memory is released when the run ends. `-AuthMethod FederatedToken` is deliberately not offered: a federated assertion runs out (Microsoft Learn: federated tokens time out and may prevent long running tasks from completing, and in Azure Pipelines a new token request fails after about 10 minutes), and a new one has to be asked for from the CI provider, a host that is not a Microsoft endpoint, which this script never calls. Use `-AuthMethod Certificate` for a run of any length, or an Azure managed identity with `-AuthMethod Az`. `docs/service-principal.md` has the verified setup step by step, which way to sign in, the application permission of each Graph call and how to grant one by script, the role assignment command and which Power Platform API calls the reader role is expected to cover, rotation and storage advice, GitHub Actions, Azure Pipelines and managed identity routes and what is not verified. `tools/Test-AppOnlyAuth.ps1` tests the token request and the signed assertion (its signature is verified with the certificate's public key), the renewal of tokens, the checks before any call, the identity shown everywhere, the advice and the scrub of the secret, and runs whole reviews against the mock tenant (`tools/EndToEndMock.ps1` gains a token endpoint for the client credentials flow); it runs in CI. All of it was tested against mocks only: the behavior against a live tenant, and which Power Platform API endpoints accept an application, are not verified.

  </details>
- **The run ends with the Not verified findings grouped by cause, the group that adds the most coverage first, with one action each.**

  <details>
  <summary>Details</summary>

  **Getting more coverage.** The run now ends with the Not verified findings grouped by what blocked them, the group that would add the most coverage first, with one thing to do for each (the Not verified list in the console result, **Appendix > Getting more coverage** in `report.html` and `report.docx`, and `CoverageGaps` in `run-summary.json`: `Rank`, `Service`, `Cause`, `Findings`, `CheckIds`, `WhatToDo`, an empty list when every check could be verified). A first-time run with a sign-in that lacks permissions used to leave the customer to read every Not verified finding one by one. The groups come only from what the run already learned: the status and message of the refused calls (in the finding, or in the API log when the finding only says it could not be read) and the existing hints, so a permission is named only when the service named it (different permissions are different groups), a check skipped with a switch is its own group that says which switch to leave out, and text from a response never reaches the summary except as a permission name. No new permission, call or sign-in, and no finding, score or existing column changes; `run-summary.json` gains one field. `tools/Test-CoverageGaps.ps1` tests the grouping, the console, both appendices and `run-summary.json`, with and without `-Redact`, on both PowerShell editions and runs in CI.

  </details>
- **`-ApiTimeoutSec` bounds each API request (default 300 seconds), so a stalled call fails that check instead of holding up the run.**

  <details>
  <summary>Details</summary>

  **Bounded API requests.** `-ApiTimeoutSec` sets the maximum wait for each API request and each page (default 300 seconds, positive integers only). Individual calls can override it internally with `Invoke-Api -TimeoutSec`. A timed-out request follows the existing logged failure and Not verified paths, so unrelated checks continue. This does not change retry rules or resubmit a Copilot Credit usage report whose submission timed out.

  </details>
- **A scan limit that cuts a step short is shown on the console, on every affected finding, in the reports and in `run-summary.json`, and never changes an exit code.**

  <details>
  <summary>Details</summary>

  **A limit that cuts a scan short cannot be missed.** Each step with a scan limit now records what it covered, also when it covered everything. When a limit bites, the console says so at the start and at the end of the step (`Dataverse checks covered 10 of 84 environments (-MaxDataverseEnvironments 10). To scan all of them, run with -MaxDataverseEnvironments 0.`), every finding of the step carries `Showing 10 of 84 environments (-MaxDataverseEnvironments 10).` (in the HTML report under what the finding says and above its evidence, in the Word report under what the finding says), the HTML summary, the HTML and Word appendix (**Scan coverage**), the Word summary and the PowerPoint deck carry a Coverage notice, **Getting more coverage** lists the limit as a cause of its own (`Scan limit`, with the parameter and the value that scans everything) in the console, the HTML and Word appendix and `run-summary.json` (`CoverageGaps`), and `run-summary.json` gains a `Coverage` block with one record per step (`Key`, `Step`, `Unit`, `Scanned`, `Total`, `Cap`, `Parameter`, `Truncated`, `WhatToDo`) and `Drift.CoverageChanged`. A scan limit is a coverage gap and never changes the exit code of `-FailOn`; the console adds a line that the verdict covers only what was scanned. `findings.csv`, `findings.json` and the other files keep their columns. The drift report says when coverage changed between two runs (a first run that scanned 10 environments followed by one that scans all 84 would otherwise show the new findings as regressions), also for an earlier `run-summary.json` that has no `Coverage` block, by reading the limits it ran with. `tools/Test-EnvironmentCoverage.ps1` tests all of it on a made-up tenant of 60 environments (the order, the limits, three failing environments, the console, the reports, `-Redact`, the exit code and the drift note) on both PowerShell editions and runs in CI.

  </details>
- **Four new documentation pages: troubleshooting, after the run, a reading guide by role and a glossary.**

  <details>
  <summary>Details</summary>

  `docs/troubleshooting.md` opens with a decision tree for the first-run failures (no internet or a proxy, `AADSTS90002`, `AADSTS50020`, `AADSTS53003`, `AADSTS65001`, a 403 with PIM not activated, an empty inventory, Not verified findings, throttling, Ctrl+C, an output folder that is not empty and Windows PowerShell 5.1) and keeps a table with one row per symptom. `docs/after-the-run.md` says what to do with the results, in order: open `report.html`, read the Summary, hand the fixes to owners with `owner-outreach.csv` and the work item files, accept a risk, track drift, share safely with `-Redact` and run in a pipeline. `docs/reading-guide.md` names the pages and files that answer the questions of each role (leadership, security, platform admin and Center of Excellence, compliance and audit, FinOps and licensing, service desk, architect). `docs/glossary.md` has one line per term, reusing the wording of the README. `docs/security.md` opens with a one-screen "Is it safe to run this?" box.

  </details>
- **`tools/Invoke-AllChecks.ps1` runs every check listed in CONTRIBUTING.md with one command.**

  <details>
  <summary>Details</summary>

  It needs PowerShell 7. It parses `Invoke-PPCSReview.ps1` on PowerShell 7 and Windows PowerShell 5.1 and every script in `tools/`, runs the lint, `tools/Export-CheckTable.ps1 -Check` and every `tools/Test-*.ps1`, prints one summary table and exits with 1 when anything fails. `-Quick` runs only the documentation checks (a few seconds), `-Only` selects tests by name, `-SkipLint` leaves out the lint and `-WindowsPowerShell` also runs every test on Windows PowerShell 5.1.

  </details>
- **`tools/New-SampleReport.ps1` writes a sample report for a made-up tenant, Contoso Energy, in which every page and file has data.**

  <details>
  <summary>Details</summary>

  It needs PowerShell 7, no tenant and no network. It loads `Invoke-PPCSReview.ps1` the way the tests do, fixes the clock (2026-12-14 for the latest run, 30 days between runs, after the day the dates on the Summary were checked), fills the state of a run from made-up data and calls `Write-Report`, so every page and file is written by the same code as in a real run. The findings use the IDs and titles of `docs/check-reference.csv`. The Estate page reads a made-up inventory (about 650 apps, flows, agents and Power Pages sites with owners, dates, sharing and connectors, and an owner lookup that includes a guest, a service account, a disabled and a deleted account), the Spend and capacity page reads what the script's own collection steps (`Test-Capacity`, `Test-CreditControls`, `Get-CopilotCreditReport`, `Test-CopilotLicense` and `Test-CopilotSpendingPolicy`) make of made-up answers from a mock network, and People and access reads the rows that the Entra and Dataverse checks hand over. Nothing is random (a seeded generator), so two runs on the same computer give the same files, `-Redact` checks the redaction against every page, and the tool fails when a file holds a path of the computer that generated it. It runs in one to two minutes. `docs/sample-report/README.md` describes it.

  </details>
- **Issue forms for a first-run problem and for a bug, and a pull request template that asks how the change was tested.**

  <details>
  <summary>Details</summary>

  The first-run form asks for the script version, the PowerShell edition and operating system, the `ERROR`, `Try` and `Details` lines or the block from `RESULT` to the end of the console (it holds the Not verified groups), whether `-Redact` was used and a redacted `api-log.csv`. The pull request template asks which `tools/Test-*.ps1` were run on which edition and for an `api-log.csv` made with `-Redact`.

  </details>
- **`docs/glossary.md` holds every term of the report's glossary, and a second test keeps the README's list of files true to the script.**

  <details>
  <summary>Details</summary>

  The terms of `$GlossaryPair` in `Invoke-PPCSReview.ps1` (the table behind **Appendix > Terms and numbers**) appear in `docs/glossary.md` word for word. `tools/Export-CheckTable.ps1` generates that block, and `Export-CheckTable.ps1 -Check` fails when it is out of date, so a term added to the script cannot be missing from the documentation (`-ScriptPath` and `-GlossaryPath` point the tool at other copies). `tools/Test-ReadmeFiles.ps1` reads `Get-ReportFileRow` and the `Get-*FileRow` function of each page, and fails when the README does not name a file the report lists or does not say what the file is for in the same words; it also fails when one of those functions is renamed, so it cannot pass by checking nothing. Both run in CI and in `tools/Invoke-AllChecks.ps1 -Quick` on PowerShell 7, and both also run on Windows PowerShell 5.1.

  </details>
- **`-CheckpointPath` and `-ResumeFrom` save the results of a long run and continue it after an interruption.**

  <details>
  <summary>Details</summary>

  **Opt-in checkpoint and resume for long runs (`-CheckpointPath`, `-ResumeFrom`).** What the steps find lives in memory until the report is written, so a closed window, a lost connection or Ctrl+C in a large tenant meant starting over. `-CheckpointPath <folder>` now saves the results to a new or empty folder after the inventory and after every step, and `-ResumeFrom <folder>` continues from it: the steps that were done are skipped (`Skipping: <step> (done in the checkpoint)`), their saved results are used, and the other steps run, so the resumed run makes fewer API calls and writes the same findings, evidence and counts as an uninterrupted one (a step that was running when the run stopped starts again from its beginning). Without the two parameters nothing is saved and nothing changes: the data files of a run on the end-to-end mock tenant are byte for byte what the previous script wrote. The checkpoint holds the real names, accounts and IDs the steps found, even with `-Redact` (redaction happens when the files are written), so it is a private working folder: the script refuses one inside the output folder, deletes it when the reports are written (and only its own files), and `.gitignore` excludes `ppcs-checkpoint*/`. It never holds a token, a response header or the sign-in. It is tied to the script version, the tenant, the `-Redact` setting and the scope and limit parameters (`-Skip*`, `-Max*`, `-StaleDays`, the thresholds, the hosts, `-AuthMethod` and the checklist), and a resume that does not match is refused with the reason before any work is done; the skipped steps are as old as the checkpoint, so a Resumed run limitation says when it was saved. Each save writes parts to a temporary name and moves them into place and replaces the manifest last, so a run that stops at any moment leaves the checkpoint of the last finished step, and a save that fails (a full disk, a value of a type it cannot keep) warns once and never stops the run. The file is read as untrusted input: a size limit for the manifest and each part, a fixed file name pattern, a depth limit, only the tags the script writes (text, numbers, dates, GUIDs, URIs, lists, sets of text, hashtables, ordered dictionaries and custom objects, so no type is created from a name and nothing is run), limits on nesting, values and text length, and a check of the findings and of each result's kind before the run's own state is replaced; no `Import-Clixml`. What the scan limits record (the scan coverage) and the Data policies page are saved too; the page is its own step (`Data policies page`), so a resumed run neither repeats its two calls nor loses the page or its files. On a made-up large tenant (20,000 apps in the inventory, 100 findings with 250 evidence rows each) the checkpoint was 11 MB, the inventory was saved once in about 20 s on PowerShell 7, each step's save took 2 to 4 s and a resume read it in about 14 s. The README has "Continuing an interrupted run" and the security notes list the file. `tools/Test-Checkpoint.ps1` tests the round trip of every value type, crafted and damaged files, every refusal, the save and restore, that a failed save never stops the run, that every script-scope variable a function writes is saved or is on a list of variables that are not results (a new result variable fails it until it is added), that a real Data policies model and the scan coverage records read back as the same values (the policy files written from the restored model equal the originals), and, against the end-to-end mock, a run stopped part-way and resumed (fewer calls, the same findings, evidence rows, score and counts, the checkpoint deleted) in CI.

  </details>
- **An end-to-end test runs the whole review against a mock tenant in CI.**

  <details>
  <summary>Details</summary>

  **An end-to-end test of the whole review in CI.** Every other test loads functions and calls them one at a time, so nothing ran `Invoke-Review` as a whole: a change to how the steps are wired together (a renamed function, a parameter one step stopped passing, a writer that needs a value another step used to set) could pass every test and still break a real run. `tools/Test-EndToEnd.ps1` now starts the real script in separate PowerShell processes against `tools/EndToEndMock.ps1`, a small deterministic mock tenant (no sign-in, no network, no random numbers, ages relative to now so the findings do not change with the date; four environments, three agents, four apps, three flows, a Power Pages site, an Advisor recommendation that answers HTTP 400, a disabled owner) and checks that a `-Format All` run with `-FailOn High` writes every file and exits with 2, that no step stops with an error (a "Check failed" finding), that `findings.csv`, `findings.json`, `run-summary.json` and `api-log.csv` agree (counts, IDs, evidence files, API calls, the expected Advisor answer), that the score and the status counts in `report.html`, `report.docx` and `report.pptx` are the ones in `run-summary.json` and that the Office packages are well-formed, that a `-Redact` run leaves none of the mock tenant's names, accounts, addresses or IDs in any text file or inside the Word and PowerPoint files, changes no result and exits with 0, and that a tenant that refuses every call is Not verified, not rated and exits with 3 under `-FailOn`, with the missing permission named in the coverage groups. A step that is wired wrongly fails it (renaming one call made it report "Check failed: Tenant settings"). It runs in CI with a 15-minute limit per step. The mock hides any administration module installed on the computer, so the test never asks for a sign-in. No script behavior changed.

  </details>
- **Run the review on a schedule and be told when something needs attention: an alert companion, a Task Scheduler registration, GitHub Actions and Azure DevOps templates and a scheduling guide.**

  <details>
  <summary>Details</summary>

  **Scheduling, recurring runs and alerting (`companions/`).** Nothing helped a customer run the review on a schedule and be told when something needs attention: the README said only that `-FailOn` sets an exit code. `companions/Send-PPCSAlert.ps1` reads a finished run folder (`run-summary.json`, `findings.json`, `drift-changes.csv` and `drift-history.csv`) and the previous run of the same tenant, which it finds next to it the way the drift report does, and decides whether to alert with five rules that each have a default: the outcome is not OK (`-OutcomeLevel`), the `-FailOn` gate failed, a Critical or High finding is new or got worse (`-NewFindingSeverity`), the maturity score dropped by 5 points (`-ScoreDropPoints`), or the newest run is older than 35 days (`-MaxRunAgeDays`, the watchdog for a schedule that stopped). A rule that cannot be evaluated is listed as not evaluated and never counts as a pass. It always writes `alert.json` and `alert.md` (plain text: counts, finding IDs and cleaned titles only, never an object name, an account, a tenant ID, a path or the webhook address, and the customer name only with `-IncludeCustomerName`) and exits with 0 (nothing to alert), 10 (alert raised) or 1 (error). It can post to a Microsoft Teams Workflows webhook (an Adaptive Card), a Slack incoming webhook or any endpoint that takes JSON. It is a dry run until `-Send`, supports `-WhatIf`, and reads the webhook address only from the environment variable `PPCS_ALERT_WEBHOOK`: https only, no redirect followed, a timeout, a retry of a 429 or 5xx answer at most twice that honors `Retry-After`, and the address is never printed (only its host). The retired Office 365 connector webhooks of Teams are not supported, and email is not built in: `alert.md` and the exit code are for the mail task of a pipeline. `companions/Register-PPCSSchedule.ps1` registers (and with `-Unregister` removes) a Windows Task Scheduler task that runs `pwsh -NoProfile -File` for the review every month or week in the folder `<OutputRoot>\<tenant>`, so every run writes `PPCS-Review-<timestamp>` next to the earlier ones. It runs as the current user with no password and no secret in the task definition, with a time limit, the alert as a second action (`-Alert`) and a daily watchdog task (`-WatchdogDays`); `-WhatIf` shows the plan and registers nothing. `companions/templates/` holds a GitHub Actions workflow and an Azure DevOps pipeline (`.template` files, so nothing runs them in this repository) with a pinned commit, read-only permissions, secrets used only as environment variables of the step that needs them, a short artifact retention with a warning that it holds tenant data, and a commented step that publishes to an access-controlled location. `docs/scheduling.md` explains how to choose a schedule, the exit codes of the review and the alert, the delivery to Teams, Slack and a generic webhook, Task Scheduler, cron and systemd examples for Linux and macOS, safe storage and retention, the watchdog and many tenants, and the README has a short section "Running on a schedule". The review script is unchanged. `tools/Test-ScheduledRuns.ps1` tests the alert decision of each rule, the files, the webhook delivery against a server on the loopback address (retries, `Retry-After`, a redirect that is not followed, https only, a dry run that connects nowhere, no address in any output), the task XML, the plan and `-WhatIf` (and, on Windows, the registration and removal of a real task in a scratch folder of Task Scheduler), and the structure of the two templates, and runs in CI.

  </details>
- **A portfolio view ranks the newest review of many tenants and can run the reviews for a list of tenants: `companions\Invoke-PPCSPortfolio.ps1`.**

  <details>
  <summary>Details</summary>

  **A portfolio for many tenants (`companions\Invoke-PPCSPortfolio.ps1`, `docs\portfolio.md`, `docs\publishing.md`).** One review covers one tenant and the drift report compares the runs of one tenant, so a consultant or a Center of Excellence with many customers or business units had no view of which tenants are worst, which got better or worse, which review is stale and which one failed. The new companion (PowerShell 7; not part of the review, which never starts it) has two modes. **Aggregate** (the default, no network, no sign-in, no token read or written) reads `run-summary.json` in every run folder under `-Path` (the layout `<root>\<tenant-slug>\PPCS-Review-<timestamp>` or a flat folder of run folders, up to three levels deep, never through a link), groups the runs by the tenant ID they record, takes the newest run of each tenant as its current state and the one before it as its previous state, and writes `portfolio.html`, `portfolio.csv` and `portfolio.json`. One row per tenant: customer, short tenant ID, run date, age in days (Stale after `-StaleAfterDays`, default 35), script version, outcome (OK, INCOMPLETE, FAILED, NOT RELIABLE, and No run, Could not read or Not recorded where the portfolio has to say so), maturity score and band, the change in points since the previous run, risk level, urgent and high-risk fixes, Not verified (and how many are Critical or High), accepted risks, relative links to `report.html`, `executive-overview.html` and `drift-report.html` when they exist, and an inline SVG score history (no script). Rows are ranked worst first: a run that could not be read, a tenant with no run, a failed run, a run that is not reliable and a tenant that is not rated come before the rated tenants, which follow by risk level, urgent fixes, high-risk fixes and score, so nothing that needs a person is hidden or averaged in (a failed or not reliable run has no score, as in the report). The totals at the top count tenants, Critical or High risk, stale and incomplete runs, the average score and the tenants that got worse. Only fields that exist in `run-summary.json` are read, an older or partial schema is read as far as it goes (a missing field is blank, never 0), and a folder that cannot be read is listed as Could not read with the reason, never skipped and never stopping the run. `findings.json` is never read, so 500 made-up tenants with three runs each take about 12 seconds and 45 MB. `-Sort`, `-TopN`, `-AsOf` and `-PassThru` are options, and `-Redact` (with `-RedactionMapPath`) replaces customer names and tenant IDs with the same pseudonym in all three files and leaves out the outcome reasons, the folder names and the links, which would show them. **Run mode** (`-ConfigPath` with a `tenants.json` or `tenants.csv`) starts `Invoke-PPCSReview.ps1` for each tenant in its own `pwsh -NoProfile -NonInteractive -File` process (never Windows PowerShell), with the output in `<root>\<slug>\PPCS-Review-<timestamp>` so that the drift feature finds the earlier runs, a per-tenant timeout that stops the whole process tree, the exit code and a log for each tenant (the console is not redacted, so the log stays in the portfolio folder and the docs say so) and a `last-attempt.json` that a later aggregate uses to show a tenant whose review failed before it wrote a run; it carries on when one tenant fails, runs at most `-MaxParallel` reviews at once (default 1, with a warning that each review already makes thousands of calls), then aggregates. The tenant file never holds a secret: a field or a parameter that is named like one, or a value that looks like a token, a key, a password or a URL with a password, is refused with a message that never repeats the value, every problem is listed at once and nothing starts; a secret comes from the environment of the process, which every review inherits. `-WhatIf` prints the plan and starts nothing, and the exit code is 2 when the portfolio was written but a review failed. `portfolio.html` is one file with nothing remote, a Content-Security-Policy that allows only its own style element by hash, no script and no inline style attribute, the report's design tokens (status chips with a glyph and a word, accessible tables, dark theme, print layout and forced colors), every tenant string encoded like the rest, and the CSV file uses the formula guard of the review's own CSV files. `docs\portfolio.md` covers both modes, a sample `tenants.json`, how to read every column and scheduled use, and `docs\publishing.md` says how to publish a run folder or the portfolio on an access-controlled host (a SharePoint library, Azure Static Web Apps with Entra sign-in, an Azure Storage static website behind a private endpoint or an internal IIS server) with each claim checked on Microsoft Learn, why a public site is never the answer and why `-Redact` comes first for anything that leaves the organization. `tools\Test-Portfolio.ps1` tests it without a tenant (PowerShell 7, in CI): ordering, totals, the change, stale, failed and unreadable runs, old and partial schemas, hostile names, `-Redact`, the policy of the page, the links, 1, 10 and 500 tenants, and run mode against a stub review script (exit codes 0 to 3, timeouts, a process left behind, secrets in the tenant file, other mistakes, `-WhatIf` and `-MaxParallel`). Nothing in the review script changed, and nothing was run against a real tenant.

  </details>

### Changed

- **Behavior changes to read before you upgrade a scheduled run.**
  - **PowerShell 7 or later is required.** Windows PowerShell 5.1 (`powershell.exe`) is refused with exit code 1 and the install command. Start the script with `pwsh -File .\Invoke-PPCSReview.ps1` and change every scheduled task, pipeline step or shortcut that starts `powershell.exe`. See Removed below.
  - **Every environment is scanned.** `-MaxDataverseEnvironments` (was 10), `-MaxEnvironmentSettingsCalls` (was 200), `-MaxEntitlementEnvironments` (was 100) and `-MaxAppSharingEnvironments` (was 25) now default to `0`, which means no limit. A run on a large tenant takes longer; see "Scan limits and large tenants" in the README.
  - **Parameters must be named.** `PositionalBinding` is off, so a value without its parameter name (`.\Invoke-PPCSReview.ps1 contoso.onmicrosoft.com`) is refused. Write `-TenantId contoso.onmicrosoft.com`.
  - **Mistyped input is refused before sign-in.** `-TenantId` takes a domain or a tenant ID (not an e-mail address or a URL), `-ClientId` takes a GUID, every number is range-checked, and `-BaselinePath`, `-HistoryPath`, an explicit `-ChecklistPath` and the parent of `-OutputPath` must exist.
  - **`-Format` is validated, and a comma list works with `-File`.** `-Format Html,Docx` works with `pwsh -File`, and a name that is not `All`, `Html`, `Docx` or `Pptx` is refused before sign-in.
  - **A non-empty `-OutputPath` is refused** unless you add `-Force`.
  - **The Power Apps admin module is opt-in.** Its sign-in fallback for the data policies needs `-UseAdminModules`, so an unattended run never waits for a window nobody can see.
  - **A refused or empty inventory asks first.** At a terminal the script prints the role, PIM and wrong-tenant advice and asks `Continue anyway? [y/N]`; in a pipeline it goes on, and the result says NOT RELIABLE.
  - **`-OpenReport` opens `report.html` only,** and a Heuristic confidence reads Pattern match in the HTML report (the CSV, JSON, Word and PowerPoint files still say Heuristic).
  - **An unread capacity number is absent, not 0.** When no Database, File or Log type returns both a total and a use, `Highest Dataverse capacity use %` is not in `run-summary.json` (it was 0 and rated OK) and the Summary says Not read. A script that reads that key must handle its absence; a value that was read is unchanged.
- **Parameters must be named, numbers are range-checked, and a mistyped tenant, path or format is refused before sign-in with a sentence.**

  <details>
  <summary>Details</summary>

  **Parameter hygiene.** Parameters must be named (`PositionalBinding` is off), `-TenantId` and `-ClientId` refuse an e-mail address, a URL or a non-GUID with a sentence, every number is range-checked (0 stays "no limit" where documented and is refused where it would read nothing), `-Format Html,Docx` works with `pwsh -File`, and `-BaselinePath`, `-HistoryPath`, an explicit `-ChecklistPath` and the parent of `-OutputPath` must exist (checked before sign-in). `Get-Help` opens with three sentences, lists `-AuthMethod`, and has a Quick look example.

  </details>
- **`-OpenReport` opens `report.html` only, and a report that cannot be opened is a warning, not an error.**

  <details>
  <summary>Details</summary>

  **`-OpenReport` opens `report.html` only** (the other pages are listed under FILES) and a report that cannot be opened is a warning that keeps the `-FailOn` exit code. The Windows PowerShell 5.1 warning now says what is slower and how to install PowerShell 7. A throttled call names the step that waits and says when its retries are used up, `-Verbose` prints one line per API call without the query string, and the post-write redaction warning lists five files and then `and N more`.

  </details>
- **Writing the evidence files and the report tables is faster, most of all on Windows PowerShell 5.1, with identical output.**

  <details>
  <summary>Details</summary>

  **Faster report and evidence writing.** Writing the evidence CSV files and drawing the report tables converted every cell through four small functions, which dominated the time to write a report for a large tenant, most of all on Windows PowerShell 5.1. Plain text and number cells now skip those functions, a table decides what each column is once instead of for every cell, and the evidence files are written in one pass instead of two. The files are unchanged: every evidence CSV, `findings.csv`, `report.html`, `executive-overview.html`, `run-summary.json`, `report.docx` and `report.pptx` of a made-up tenant were compared before and after on both editions (identical apart from time stamps). Writing the reports for 100 environments, 60 agents and 108 findings with 25 evidence rows each took 24.2 s before and 17.5 s after on PowerShell 7.7 (38.3 s before and 21.2 s after on Windows PowerShell 5.1), and the evidence CSV export alone is 7 to 18 times faster. `tools/Test-OutputFastPaths.ps1` compares the output with the original code cell by cell and fails when plain cells call the helpers again; it runs in CI on both editions.

  </details>
- **Every environment is scanned by default: the four environment limits now default to `0` (no limit) instead of 10, 200, 100 and 25.**

  <details>
  <summary>Details</summary>

  **All environments are scanned by default.** A report from a larger tenant said some checks returned only the first 10 environments. The Dataverse checks (auditing, administrators, teams, business units and column security, agent author roles, application users, service endpoints, environment variables and publishers, agent topics and knowledge, flow definitions, agent access control, environment security settings, transcript and guest access) ran on the first 10 environments (`-MaxDataverseEnvironments` defaulted to 10, Default, Production and Sandbox first) and noted it in one line among the limitations, while the numbers looked complete. `-MaxDataverseEnvironments`, `-MaxEnvironmentSettingsCalls` (was 200), `-MaxEntitlementEnvironments` (was 100) and `-MaxAppSharingEnvironments` (was 25) now default to `0`, which means no limit; a number still limits the scan as before, and `0` used to scan nothing, so no working command line changes meaning, and a tenant with fewer environments than the old limits behaves as before. A negative value is refused. The console says up front when more than 25 environments will be scanned, and the progress lines count all of them. Measured on a made-up tenant, the Dataverse steps make about 31 calls for each environment and the other per-environment steps about 2 more, one after the other, so a large tenant takes a while (the README, "Scan limits and large tenants", has the numbers and the guidance). When a limit is set, the settings, Managed Environment settings and credit entitlement steps now also pick the Default, Production and Sandbox environments first (they used an arbitrary order). The access review, the agent topic and knowledge scan and the flow definition scan no longer ask an environment again that the first Dataverse step could not open: their results and "not readable" counts are the same, but a 403 or a timeout now costs two calls instead of two for each step. `-FlowRunSampleLimit` and the per-environment item limits keep their defaults.

  </details>
- **`report.html`, the executive overview and the drift report share one design system with readable type, status chips that never rest on color alone and plain table headers.**

  <details>
  <summary>Details</summary>

  **A new look for the HTML report.** `report.html`, `executive-overview.html` and `drift-report.html` share one design system: a five-step type scale with nothing under 13 px, tinted neutrals with one blue accent, light status chips that show a glyph and the word (so a status never rests on color), one solid chip only for a Critical priority, no side or top stripes, borderless sections, a compact hero and a skip link. Tables show plain-language headers (`Risk score`, `Credits (30 d)`), right-align numbers, leave out columns that are empty in nearly every row and name them under the table, and say `Not read` instead of showing a blank. The status names, every number, score and finding, and the CSV, JSON, Word and PowerPoint content are unchanged, except that a Heuristic confidence reads Pattern match in the HTML.

  </details>
- **The report's pages sit under five navigation groups: Brief, Plan, Explore, Evidence and Method.**

  <details>
  <summary>Details</summary>

  **Report navigation in five groups.** The topics sit under Brief, Plan, Explore, Evidence and Method (the group you are in shows its pages as a second row, a Menu replaces the bar on small screens, and the other report files are a Related documents group), and Environments, Agents and Usage now follow the Scorecard under Explore. `report.docx` and `report.pptx` follow the same order. Estate, People and access, and Spend and capacity are reserved: each appears only once it has content, so nothing changes in a report today.

  </details>
- **Pages say Not read instead of drawing a misleading zero or an empty meter, and counts read `1 gap` and `3 gaps`, not `gap(s)`.**

  <details>
  <summary>Details</summary>

  **Report state fixes.** A Scorecard area with no score shows a solid bar that says Not scored and links to its manual checks; a Summary meter, a credit or audit cell that could not be read says `not read` (a 0 / 0 meter no longer draws a full bar); the Usage "Highest used" lists are replaced by one line when every count is zero or blank; a Pass that left part of the data unread is a hollow chip; and counts read `1 gap`, `3 gaps` instead of `gap(s)`. The Data policies tile, column and filter for connectors that policies treat differently use one definition (the policies that apply to the same environments disagree), also in the Word report. `tools/Test-OutputFastPaths.ps1` now exercises its table options (it passed them positionally, so it never did) and checks the new table behaviors and that every report helper encodes tenant text.

  </details>
- **The README is a front door, and the per-check reference moved to `docs/checks.md`.**

  <details>
  <summary>Details</summary>

  The README opens with one sentence of value, who it is for, the requirements, three commands to a first report with the expected console lines, and links to troubleshooting, the steps after a run, the reading guide and the sample. The parameters are grouped by purpose, the supported platforms are stated, and Troubleshooting is a short pointer to `docs/troubleshooting.md`. The tables of "All checks at a glance" moved to `docs/check-reference.md` (generated) and the per-check entries of "What it checks" moved word for word to the new `docs/checks.md`, one section per area; the README keeps a generated 18-row summary by area and the anchors `#what-it-checks`, `#all-checks-at-a-glance` and one for each area. `tools/Export-CheckTable.ps1`, `tools/Test-ReadmeCoverage.ps1` and `tools/Test-Checklist.ps1` read and write the new places and still fail when a check is missing from the CSV, from `docs/checks.md` or from the checklist; `Export-CheckTable.ps1` also stamps the number of checks, areas and framework items into the README, CONTRIBUTING.md and the pages of `docs/`, so the numbers cannot disagree, and `Test-Checklist.ps1` also fails when an ID in `docs/check-reference.csv` is not a checklist item.

  </details>
- **CONTRIBUTING.md starts with how to propose a change and describes the test tooling as it is.**

  <details>
  <summary>Details</summary>

  It said there was no automated test suite for the checks; it now describes the mock-based tests, `tools/Test-ReadmeCoverage.ps1`, `tools/Test-Checklist.ps1` and the new `tools/Invoke-AllChecks.ps1`, and steps 5 and 6 of "Adding a check" point to `docs/checks.md` and `docs/check-reference.csv`.

  </details>
- **Every CHANGELOG entry starts with a one-sentence headline, and its full text sits under Details.**

  <details>
  <summary>Details</summary>

  Nothing was removed. Two counts that disagreed were reconciled inside the details: the number of automated checks (178, with the 177 of the first table explained) and the number of framework items with an automated finding (102, or 104 with `-UseAdminModules`).

  </details>
- **The README and the pages of `docs/` describe the Summary, Estate, People and access, Spend and capacity, Agents and Environments pages, their files and the access they need.**

  <details>
  <summary>Details</summary>

  The README's What you get, What's new, Output files (each file with the purpose the appendix of the report gives it), Reading the report (a new section on the Summary and a page-by-page list of what each new page answers), Access required (the two optional reads of Spend and capacity, `directory/subscriptions` and the environments of each billing policy, and the connector catalog read that now also asks for the release stage), Governance KPIs and the Word and PowerPoint descriptions follow the shipped pages; the Executive summary tiles and the Provisional wording are replaced by the verdict and the run outcome note (INCOMPLETE, NOT RELIABLE, FAILED). `docs/reading-guide.md` points each role to the real pages and files (the CISO, security operations and compliance rows to People and access and `privileged-access.csv`; the doors of the Summary in their real order), `docs/after-the-run.md` adds Dates that matter, Decisions for you and the People and Estate files, `docs/troubleshooting.md` the Not read cases of the new pages, `docs/security.md` the new files and the CSV writers, and `docs/sample-report/README.md` the files of each page. `docs/glossary.md` gains the terms of the People and access and Agents pages.

  </details>
- **Every test runs on PowerShell 7, and `tools/Test-TestPolicy.ps1` keeps it that way.**

  <details>
  <summary>Details</summary>

  **The tests run on PowerShell 7 only.** CI ran every check twice, once on PowerShell 7 and once on Windows PowerShell 5.1, which took about 5 of the 9 minutes of a run for tests that never touch anything specific to 5.1. Every `tools/Test-*.ps1` now starts with `#requires -Version 7.0` and stops at once with a clear message in Windows PowerShell 5.1, a test that starts a separate process uses the one that runs it (`tools/Test-OfficeReports.ps1` chose `powershell` or `pwsh` by edition and now uses the running PowerShell), and the workflow runs every step with `shell: pwsh`. `tools/Test-TestPolicy.ps1` is new and runs in CI: it fails, with what to do, when a test lacks the `#requires` line, a tools script other than the refusal test starts Windows PowerShell, a workflow step has no `shell:` or uses another shell than `pwsh`, or a test is not run by a `pwsh` step, and it proves each rule against made-up violations. The only test that starts Windows PowerShell 5.1 is `tools/Test-PowerShell7Required.ps1`, as a child process, to prove that the script refuses it. CONTRIBUTING.md gains "Tests run on PowerShell 7" (how to run a test and how to add one). The earlier plan of a small Windows PowerShell 5.1 smoke job was dropped together with the support for 5.1 (see Removed below).

  </details>
- **Evidence tables get the owner's friendly name faster.**

  <details>
  <summary>Details</summary>

  **Faster owner names in evidence tables.** `Add-EvidenceOwner`, which adds the owner's friendly name to the evidence tables of agents, apps, flows and environments when the report is written, called a function for every row (the owner lookup and the name lookup) and walked a pipeline for each table, which took 3 to 4 s of the report write for 2,700 evidence rows. It now reads each table's owner column in one pass without a function call per row, names each distinct account once, and finds the accounts that still need a Microsoft Graph lookup (`Resolve-EvidenceOwnerName`) the same way and with a set instead of a list search. The evidence tables, evidence CSV files and the accounts looked up (the same IDs in the same order) are unchanged: a corpus with hashtable, string and .NET object rows, names that differ only by case, empty and missing owners, an owner shared by two resources, and every table shape was compared with the previous code and is identical, as is the 2,700-row and 20,000-row benchmark data. For 2,700 rows the step took a median of 4.1 s before and 1.4 s after on PowerShell 7.7, and 10.7 s before and 4.0 s after for 20,000 rows. `tools/Test-OutputFastPaths.ps1` keeps the previous code as a reference, compares the output and fails when a table is read with a function call per row again.

  </details>
- **The owner's title is written one way: Principal Microsoft Cloud Solution Architect.**

  <details>
  <summary>Details</summary>

  **The owner's title is written one way.** The README and CONTRIBUTING.md contact lines, the blog post, the script header and the About card of every report now say "Principal Microsoft Cloud Solution Architect" (they said "Cloud Solution Architect", the About card "Cloud Solution Architect, Microsoft"). The generic suggestion to contact "a Microsoft Cloud Solution Architect (CSA)" is unchanged, and so are the names in the redaction keep list. The committed sample report under `docs\sample-report` is generated and shows the old title until it is regenerated. `tools/Test-DocsConsistency.ps1` fails when one of those places gives another title.

  </details>
- **The README, the blog post and the sample report page are brought up to date: the PowerShell 7 support dates, what was tested on each platform, the GitHub Pages links and version 2.3.0 in the blog post.**

  <details>
  <summary>Details</summary>

  **The README, the blog post and the sample report page are up to date.** The README says that the Microsoft Learn support lifecycle page lists 10 November 2026 as the end-of-support date of PowerShell 7.4 and 7.5 (that date has passed), recommends PowerShell 7.6 (long-term servicing, supported until 14 November 2028) and says that the script refuses to start below PowerShell 7.0. The Supported platforms table now says what was tested: CI runs on Windows only; `tools/Test-EndToEnd.ps1`, which runs the whole review against a made-up tenant, passed on Ubuntu 24.04 under WSL with PowerShell 7.6 (run by hand); macOS and Azure Cloud Shell were not tested (Microsoft Learn lists PowerShell 7.4 in Cloud Shell). The screenshot walkthrough and the interactive sample report are linked from the top of the README and from `docs/sample-report/README.md` now that GitHub Pages serves them, and the `-DeveloperEnvironmentDeadline` row says that 15 December 2026 has passed and that Microsoft Learn lists deletion from 15 January 2027. `docs/blog-post.md` is rewritten for version 2.3.0: how to run it, what to look at first, the answer-first paged report, the new pages, scanning every environment by default, `-FailOn`, `-Redact`, and why PowerShell 7 is required. The script is unchanged.

  </details>

### Removed

- **BREAKING: Windows PowerShell 5.1 is no longer supported, and the script needs PowerShell 7 or later.**

  <details>
  <summary>Details</summary>

  **BREAKING: Windows PowerShell 5.1 is no longer supported. The script needs PowerShell 7 or later.** Starting `Invoke-PPCSReview.ps1` in Windows PowerShell 5.1 (`powershell.exe`) now ends at once with exit code 1 and a message that says PowerShell 7 is needed and gives `winget install --id Microsoft.PowerShell --source winget`, the Microsoft Learn page for the MSI and ZIP packages and `pwsh -File .\Invoke-PPCSReview.ps1` (it replaces the warning that only recommended PowerShell 7). Why: Windows PowerShell 5.1 gets servicing with Windows and no new features, while Microsoft supports PowerShell 7.6 (long-term servicing) until 14 November 2028; Microsoft recommends PowerShell 7 for the Azure (`Az`) and Microsoft Graph modules; and 5.1 cost this script real defects (response headers lost so that `Retry-After`, request IDs and the credit report `Location` were ignored, JSON arrays returned as one object, large inventory responses that failed, report and Dataverse steps 2 to 3 times slower) and about 5 of the 9 minutes of every CI run. **How to move:** install PowerShell 7 (`winget install --id Microsoft.PowerShell --source winget` on Windows 10 and 11, the MSI package on Windows Server, or the ZIP package when you have no administrator rights; it installs next to Windows PowerShell and removes nothing) and start the script with `pwsh -File .\Invoke-PPCSReview.ps1` and the same parameters. Change every scheduled task, pipeline step or shortcut that starts `powershell.exe` to `pwsh`: they would otherwise end with exit code 1 and the message. Nothing else changes: parameters, checks, findings, scores, files and exit codes are the same on PowerShell 7, and the opt-in modules work there (`Az.Accounts`, `MSCommerce` and `MicrosoftTeams` support PowerShell 7; the Power Apps administration module, used only as the last fallback for data policies, is documented for Windows PowerShell 5.x only and imports in PowerShell 7.7.1, but its sign-in could not be tested without a tenant). Removed from the script: the response-body branch for the 5.1 `WebResponse`, the string branch of the `Retry-After` reader, the `-NoTypeInformation` switch selection, the explicit `Add-Type` of the Office writers, the `ConvertFrom-Json -Depth` probe, the baseline unrolling and the `PowerShell` field and edition refusal of the checkpoint manifest (a checkpoint is no longer tied to the edition; the feature is unreleased, so no released format changes). The whole file must still parse in Windows PowerShell 5.1, because a `#requires -Version 7.0` line would stop 5.1 with a generic message that has no install command. CI no longer has a Windows PowerShell 5.1 job: `tools/Test-PowerShell7Required.ps1` starts `powershell.exe` once to prove the refusal, and `tools/Test-TestPolicy.ps1` allows nothing else to. This is a breaking change for anyone who still runs the script in Windows PowerShell 5.1, so it deserves a new version number when it is released.

  </details>

### Fixed

- **A table header no longer covers the rows under it, and the exception register on the Accepted risks page is laid out cleanly: no empty gap above it, a narrow Row column, dates and states that stay on one line, a scrollbar that follows the dark theme and a hint when it scrolls sideways.**

  <details>
  <summary>Details</summary>

  **Sticky table headers.** A table header sticks under the navigation bar (`position:sticky;top:var(--navh)`). A table wrapper that scrolls sideways is also the scroll container of its header, so the header stuck to the wrapper instead of the page, was pushed down by the height of the navigation bar and was drawn over the first rows, leaving an empty gap where it should have been. It happened in every wrapper below 1101 px (every table of a report on a tablet or a small window) and in any wider table that the page marks as scrolling, such as the exception register. The header is now plain (`position:static`) in a wrapper that scrolls and stays sticky everywhere else. `tools/Test-TableLayout.ps1` works out which rule wins at widths from 390 to 1920 px, with and without the scroll mark, and fails when a header is sticky inside a wrapper that scrolls or when a new rule makes a wrapper scroll without a plain header.

  **Exception register.** The three wide columns (Finding, Reason and Notes) had a floor of 16 rem each, so the eight columns needed 1347 px and the table scrolled even on a wide screen. The register now uses a floor of 11 rem, keeps State, Owner, Approved by and Expires on one line (`Format-HtmlTable -NoWrapColumns`, which marks the cells `nw`), and fits a 1366 px window without a sideways scroll. The Expires column of the table of accepted findings above it keeps its dates on one line too. A first column that holds only numbers (Row, #) no longer gets the 8.5 rem floor meant for a name column, which left a wide empty gap before the text in the register and in evidence tables. A table that does scroll says so above itself (`Scroll sideways to see every column`, on screen only), and its scrollbar follows the color scheme (`color-scheme` and `scrollbar-color`) instead of staying white on the dark page.

  </details>
- **`-Redact` now also replaces a guest sign-in name such as `alex_fabrikam.com#EXT#@contoso.onmicrosoft.com` that no check registered (for example an administrator who left between two runs in the drift report), and a long unbroken path or name in a page lead no longer makes the report scroll sideways on a phone.**

  <details>
  <summary>Details</summary>

  **Guest sign-in names in `-Redact` runs.** The catch-all pattern for email addresses did not allow the `#` of `#EXT#`, so a guest sign-in name that was not registered from a live read (the administrators who left between two runs in `drift-changes.csv` and `drift-report.html`) kept the guest's name and domain in front of the redacted tenant name. The pattern now matches the whole name, and `tools/Test-Security.ps1` checks it. The lead sentence of a page wraps a long unbroken text (a file path in the checklist-not-found note) instead of widening the page.

  </details>
- **`-Redact` now also hides the names of custom connectors on the Estate page when the connector catalog could not be read.**

  <details>
  <summary>Details</summary>

  **`-Redact` and an unread connector catalog.** The ID of a custom connector holds the name its maker chose (for example `shared_contoso-5fhr-5fpayroll-...`). The Estate page registered a connector for `-Redact` only when it was not in the connector catalog, so when the catalog read failed or returned nothing, no connector was registered and the IDs of custom connectors were written as they are in `connector-usage.csv`, the Estate page, `report.docx` and `report.pptx`, while the check after writing still said it passed. The run now registers every connector ID on an asset when the catalog is unread, and the text the page shows for it (without control characters), so every connector shows as a pseudonym and the Connector catalog line says why. With the catalog read nothing changes. `tools/Test-EstatePage.ps1` covers a failed and an empty catalog, every file of the run, and that the check after writing can find a connector ID.

  </details>
- **People page: an environment that no step could read says Not read, not 0, and a long list of teams no longer takes minutes.**

  <details>
  <summary>Details</summary>

  **Follow-ups to the People and access page and to the Agents and Environments additions.** In the environment table of the People page, an environment that refused the read, or that the Dataverse scan limit left out, showed 0 for other admin or build roles, teams and groups, application users and guests; each column now says Not read unless the step that fills it read that environment (Guests is a floor, such as `0+`, when only one of its two steps did). The member counts of teams were looked up in the whole team list for every team, so an environment with thousands of teams (a maker decides how many a developer environment has) took minutes; they now come from an index, with the same rows. A table that is cut now says so wherever it is cut: the agent build register on the Agents page, and the tables of the Word report and the deck that list only the first rows (`Showing the first 25 of 30 environments`). An agent that does not report its Microsoft Entra Agent ID is Not reported, not No, in the register and in `agent-risk-register.csv`, and the sentence says how many agents report one. A count of one reads as one (`1 account holds`, `1 account is PIM eligible`, `1 is beyond the scan limit`).

  </details>
- **A rejected token and a missing role get different advice, and the console no longer shows HTTP 200 as a cause or writes `finding(s)`.**

  <details>
  <summary>Details</summary>

  **Clearer causes and plurals.** A rejected token (HTTP 401: sign in again with an account of the tenant) and a missing role (HTTP 403) no longer get the same advice, an answer that arrived in an unexpected shape is no longer given `HTTP 200` as its cause, and the console writes "1 finding" and "3 environments" instead of `finding(s)` and `environment(s)`.

  </details>
- **An unattended run no longer waits for a Power Apps admin module sign-in window that nobody can see: the fallback now needs `-UseAdminModules`.**

  <details>
  <summary>Details</summary>

  **A run no longer waits for a sign-in window nobody can see.** When the BAP data policy endpoints did not answer and the `Microsoft.PowerApps.Administration.PowerShell` module was installed, the script imported it and called `Add-PowerAppsAccount` with no switch, which opens an interactive sign-in. In a pipeline or scheduled task nobody can answer it, so the run waited indefinitely (more than 5 minutes in a simulated outage), and it broke the rule that a module with its own sign-in runs only behind `-UseAdminModules`. The fallback is now part of `-UseAdminModules` (it also imports the module with `-DisableNameChecking`, which removes the unapproved-verb warnings); without the switch the data policy check is Not verified as before and the report lists a limitation that names the switch. `tools/Test-GovernanceChecks.ps1` tests both paths.

  </details>
- **Object-valued flow triggers no longer skip the rest of the apps, flows and sites step.**

  <details>
  <summary>Details</summary>

  **Flow trigger grouping.** Inventory trigger grouping and flow-run evidence use one normalization helper for strings, objects and missing values. Object-valued triggers no longer cause a comparison exception that skips the rest of the apps, flows and Power Pages step; existing string labels are preserved.

  </details>
- **A malformed paged answer is now a failure, not a successful empty inventory.**

  <details>
  <summary>Details</summary>

  **Paged API response validation.** Empty collections remain valid, including empty root arrays on both PowerShell editions. Missing or malformed collection envelopes now fail explicitly instead of becoming a successful empty inventory; malformed later pages do not leave success-shaped partial results.

  </details>
- **Missing evidence from an earlier run is a coverage limitation, not proof that configuration was added or removed.**

  <details>
  <summary>Details</summary>

  **Historical evidence availability.** Missing or unreadable evidence is recorded as a limitation and excluded from configuration-table comparisons, rather than interpreted as an empty table that manufactures added or removed rows. Genuine empty tables and complete history remain comparable.

  </details>
- **A failed clipboard copy still opens the finding and tells you to copy the link from the address bar.**

  <details>
  <summary>Details</summary>

  **Finding-link clipboard fallback.** A failed clipboard copy opens the finding and announces that the link can be copied from the address bar. Successful copies keep their feedback, and browsers without the clipboard API retain normal anchor navigation.

  </details>
- **On Windows PowerShell 5.1 the script now reads `Retry-After`, request IDs and error hints, which it silently missed before.**

  <details>
  <summary>Details</summary>

  **Response headers on Windows PowerShell 5.1.** The code that read `Retry-After`, request IDs, error hints and the `Location` header named `System.Net.Http` types, which Windows PowerShell 5.1 does not load, so on that edition the error was swallowed and every header read returned nothing: a throttled call waited 3, 5, 9 and 17 seconds instead of the time the service asked for, `api-log.csv` had no request ID, a refused call lost its error-code hint, and the Copilot Credit usage report (the 18.6 and 18.7 fallback) could not find the address of its operation. Headers are now recognized by their members, so both editions read them the same way, and a `Retry-After` given as an HTTP date is honored as well as one given in seconds (still capped at two minutes). PowerShell 7 behavior is unchanged. `tools/Test-ResponseHeaders.ps1` sends real HTTP responses from a loopback server (no tenant) on both editions and runs in CI; before the change 13 of its 22 checks failed on Windows PowerShell 5.1.

  </details>
- **Guest user lists were read as 100 rows, not 200; they now read two pages and say when a list is cut.**

  <details>
  <summary>Details</summary>

  **Guest user lists were cut at 100, not 200.** Finding 5.7 and the team guest membership read asked Dataverse for `$top=200` together with a page size of 100. Microsoft Learn says `$top` is ignored when a page size is set, so only the first page came back and its next link was never read, while the finding said the list was capped at 200 and the "cut" flag (`-ge 200`) could never be true. Both reads now read two pages of 100 and, when a list is cut, add a limitation and mark the team counts as lower bounds. A tenant with 100 or fewer guests per environment is unchanged. `tools/Test-EnvironmentCoverage.ps1` tests it with a two-page answer.

  </details>
- **The Summary and the Spend and capacity page rate the highest capacity use with one rule, a capacity use that was not read is no longer 0 percent and OK, and one size reads the same in the page, the CSV file, Word and the deck.**

  <details>
  <summary>Details</summary>

  **One rule for capacity, one format for sizes, a note on every cut table.** The Summary rated the Highest Dataverse capacity use number with fixed thresholds (OK to 70 percent, Watch to 85, Needs action above) while the Spend and capacity page rates a capacity type Needs action only when it is above its entitlement and the service does not report it as covered, Watch from 85 percent or when covered, and OK below, so at 93 percent the Summary said Needs action and the page said Watch. Both now use the rule of the page, and a type that needs action besides the one shown is named. When no Database, File or Log type returned both a total and a use, the number was set to 0 percent and rated OK; now the key `Highest Dataverse capacity use %` is absent from `run-summary.json` and the Summary says Not read with the reason (a value that was read does not change). Word and the deck printed megabytes as gigabytes with one decimal (30 MB as 0.0 and an 8 MB overage as Over by 0.0 next to Needs action) while the page printed two; all four now use one format, and a size above zero that rounds to nothing reads <0.01 GB, never 0. Every Spend table that shows part of its rows (the environments that draw on the tenant pool, reclaimable storage, spending and billing policies, where each capacity total comes from, the other entitlement types and the credit tables of the deck) says `Showing N of M` and names the CSV file with the rest, and a count of one is written in the singular (`The environment read returned no Copilot credit entitlement`, not `None of the 1 environments`). `tools/Test-SpendPage.ps1` checks each of these, and each check fails on the earlier behavior.

  </details>
- **A documentation test keeps the counts, the owner's title, the file lists and the parameter help true.**

  <details>
  <summary>Details</summary>

  **Documentation figures agree again, and a test keeps them that way.** The 2.2.0 notes stated the number of automated checks and the checklist coverage in different ways in different entries. They now agree with the check table and the README. `tools/Test-DocsConsistency.ps1` reads the check table and the checklist and fails when the README, the check reference, the blog post or one CHANGELOG section states a count two ways, when a heading carries text, when a document gives the owner's title another way, when a script in `tools\` is missing from the README or CONTRIBUTING.md, when a `Test-*.ps1` script does not run in the CI workflow, when a document says "in", "with" or "plus" "this pull request", when a parameter of the script has no `.PARAMETER` help or no row in the README parameter table (or either names a parameter that does not exist), and when the README states another number of highest-value checks or Start here rows than the script lists. It runs in CI. No script behavior changed.

  </details>
- **The expected Advisor HTTP 400 is no longer counted as a failed call in Data collection health.**

  <details>
  <summary>Details</summary>

  **The expected Advisor HTTP 400 is no longer a failed call in Data collection health.** A recommendation that applies to the whole tenant has no resource list, and the Advisor resources call answers HTTP 400 "does not support resource listing". The Advisor step already treated that as expected (its own console line and counter), but the Data collection health appendix, the failure causes, run-summary.json (`Api.Failed`) and the Not verified groups still counted it as a failed call, so a tenant with that recommendation showed a lower success rate and a failure cause "HTTP 400" that nobody had to fix. The call is now marked as an expected answer in memory: it is left out of the failed counts, the failure causes and the status a Not verified finding names, the appendix (HTML and Word) says how many answers were expected, and `run-summary.json` gains `Api.Expected`. `api-log.csv` is unchanged (the same nine columns, and the call is listed with its HTTP 400 and the service message, as answered), and every other call, including any other 400, a 403 and a 500, is counted as before. `tools/Test-AdvisorProgress.ps1` and `tools/Test-CoverageGaps.ps1` test the counts, the causes, the files and the unchanged log.

  </details>
- **Getting more coverage names an answer in the wrong shape correctly.**

  <details>
  <summary>Details</summary>

  **Getting more coverage names an answer in the wrong shape correctly.** When a service answered successfully but the response did not hold the settings a check reads (for example a managed environment response without `governanceConfiguration`, or a Microsoft 365 Copilot read in a changed preview shape), the Not verified group was called "HTTP 200" with the action "Read the Detail of each finding", or "Not available (see each finding)" for the findings that say "The service answered, but not in the documented shape". Both are now one group per service called "Answered, but not in the documented shape", with the action "The service answered, but the response did not have the settings this check reads, so nothing could be verified. Check api-log.csv, then verify these settings in the admin center. A preview contract can change." The findings themselves, the other groups and their order are unchanged. `tools/Test-CoverageGaps.ps1` fails against the previous code.

  </details>
- **The security notes no longer describe themselves as part of a pull request.**

  <details>
  <summary>Details</summary>

  **The security notes no longer describe themselves as part of a pull request.** "What was reviewed" in `docs\security.md` said "Review of version 2.2.0 plus the changes in this pull request", wording that was true only while that pull request was open. It now says it is a review of version 2.2.0, says the Git history it scanned was the 77 revisions that existed then, and says that changes after 2.2.0 are covered by the tests in CI and not by that review.

  </details>
- **Every test script is described in the README and CONTRIBUTING.md.**

  <details>
  <summary>Details</summary>

  **Every test script is described.** The README's Repository contents table had no row for `Test-ApiFailures.ps1`, `Test-ApiPaging.ps1`, `Test-FlowTrigger.ps1`, `Test-HistoryEvidence.ps1` and `Test-FindingLinks.ps1`, and the "Checks to run before a pull request" list in CONTRIBUTING.md did not include `Test-AdvisorProgress.ps1`, although all of them run in CI. They are now listed, with what each one checks, and `tools/Test-DocsConsistency.ps1` fails when one is missing again.

  </details>
- **`Get-Help` documents `-AuthMethod`.**

  <details>
  <summary>Details</summary>

  **`Get-Help` documents `-AuthMethod`.** The help of the script had no `.PARAMETER AuthMethod` entry: its text (DeviceCode, Az or Token) sat at the end of the description, so `Get-Help .\Invoke-PPCSReview.ps1 -Parameter AuthMethod` showed nothing for it. It is now its own parameter entry with the same words.

  </details>
- **Start here is described as 14 checks plus two usage-first rows, everywhere.**

  <details>
  <summary>Details</summary>

  **Start here is described as 14 checks plus two usage-first rows, everywhere.** The Start here table has 16 rows (the framework's 14 highest-value checks, then the most-used and unused assets rows that are ranked by usage). The framework document's heading and the PowerPoint deck said 14 plus usage-first, but the "How to use it" table of the document said "the framework's 16 highest-value checks", and the README said 16 highest-value checks three times. The README and that one sentence of `PowerPlatform_CopilotStudio_Security_Review_v2.docx` now say "16 rows: the 14 highest-value checks plus the usage-first rows for most-used and unused assets"; the deck was already correct and is unchanged. Only that sentence changed in the document (`word/document.xml`; every other part of the package is byte for byte the same), and it opens in Word without a repair prompt.

  </details>

## 2.2.0 - 2026-12-06

### Added

- **A Data policies page shows every data policy and advanced connector policy, where it applies and how it treats each connector, with a Word section, PowerPoint slides and six CSV files.**

  <details>
  <summary>Details</summary>

  **A Data policies page, a Word section, PowerPoint slides and six CSV files for every data policy and advanced connector policy.** `report.html` gains a **Data policies** page (between Environments and All findings, with its own navigation entry, Next and Previous buttons and `#policies` deep links) that shows, for every data policy (DLP) and every advanced connector policy (ACP): its scope (all environments, all except a list, selected environments, one environment, or an environment group or environment for an ACP), where it is assigned, and its settings in plain language (default group for new connectors, connectors per group, custom connector URL patterns, connector endpoint rules and action rules when the policy data includes them, who created and changed it, and for an ACP the allowlist and its action limits); every environment with the policies that apply to it and a status (a data policy, a data policy and an ACP, ACP only, **No policy** or Not determined); **policy sets** that combine the environments that get exactly the same policies and show the combined effect per connector as Microsoft Learn documents it (Blocked in any applicable policy blocks the connector, an allow never overrides a block, an ACP blocks a catalog connector it does not allow); an environment by policy matrix; and a connector by policy matrix that flags connectors the policies treat differently. It is interactive (search, type and scope filters, expand and collapse all, an environment picker, a no-policy filter, a connector search with classification and "only differences" filters, comparing up to three policies side by side, sortable tables, copy and download CSV of the table as shown with formula-leading cells neutralized, and `#pol-N`, `#acp-N`, `#polenv-N` and `#pset-N` deep links), reads as real HTML tables with every card open when JavaScript is off, prints fully expanded, supports the dark theme, narrow screens and reduced motion, and keeps the report's Content-Security-Policy (the page script is part of the one report script, so the hash covers it and the report still has exactly two inline scripts). Tables show the first 100 rows with a visible "Showing N of M" count and a button for the rest. The 4.1 finding, Start here and the Scorecard link to the page. `report.docx` gains a **Data policies and advanced connector policies** section (summary, how to read it, a policy table, the settings of each policy, the environments with a repeated header row, the policy sets and the connectors that policies treat differently) and `report.pptx` gains up to four slides (summary with a coverage bar, the policies and where they apply, the policy sets and their combined effect). New files, written whatever `-Format` says: `data-policies.csv`, `data-policy-connectors.csv`, `data-policy-rules.csv`, `data-policy-assignments.csv`, `environment-effective-policies.csv` and `data-policy-effective-connectors.csv`; `run-summary.json` gains a `PolicyInventory` block. **In this repository ACP means advanced connector policy** (checklist item 4.5), the allowlist that Microsoft Learn describes, not endpoint filtering or action control, which are data policy features and are shown with the data policy that holds them. **Data and permissions:** data policies come from the call check 4.1 already makes; advanced connector policies come from one optional extra read of `governance/ruleBasedPolicies` and one of `governance/ruleBasedPolicies/assignments` on `api.powerplatform.com` with the existing sign-in, token audience and retry rules (a server error is not retried), so no new permission or sign-in is needed. A 403 or 404 on either read, `-SkipLegacyApis` and a data policy list that could not be read are limitations on the page, never findings, and no environment is called "No policy" when what covers it could not be read. ACP-only mode is not read because Learn does not document how it appears in the API. No finding, score or existing file changes. `-Redact` replaces policy names and IDs, who changed a policy, environment group names, custom connector names and IDs, and the hosts in URL patterns and endpoint rules in every new output, and the post-write scan covers the new CSV files, the page and the Office files. `tools/Test-DataPolicyPage.ps1` tests all of it without a tenant on both PowerShell editions and runs in CI.

  </details>
- **Every run also writes a Word report and a PowerPoint deck, and `-Format` chooses which documents to write.**

  <details>
  <summary>Details</summary>

  **A Word report and a PowerPoint deck, and a `-Format` switch.** Every run now also writes `report.docx` (a Word report: cover, a contents list, the executive summary, since the last run, tenant configuration drift, Start here, the roadmap, accepted risks, the scorecard, usage, the agent risk register, the environment profile, every finding with its evidence and Microsoft Learn links, the manual checks and the appendix) and `report.pptx` (a 16:9 deck with a score gauge, the status and severity charts, what to fix first, the roadmap, Start here, a scorecard bar chart, usage, agents, environments, the critical and high findings paged six to a slide, manual review items, how complete the picture is, next steps and an appendix, each slide with a title, a footer, a slide number and casual speaker notes). Both are built from the same results as `report.html`, so the numbers match, and they follow `-Redact` (names, properties included; the post-write check now scans inside them). **`-Format`** takes `All` (the default), `Html`, `Docx` or `Pptx`, one or several values (`-Format Html,Docx`; an invalid value is refused before sign-in). `Html` also controls `executive-overview.html` and `drift-report.html`, which are written whenever HTML is and not otherwise; the CSV and JSON files, `run-summary.json`, `api-log.csv`, the hand-off files and the drift CSV files are written whatever `-Format` says and are unchanged. `-OpenReport` opens `report.html` (with its extra pages) when it was written, otherwise `report.docx`, otherwise `report.pptx`. The console says `Writing the Word report...` and `Writing the PowerPoint deck...`, then how many pages (an estimate) or slides, tables, kilobytes and seconds, and the Done lines add `Word report:` and `PowerPoint deck:`. A document that cannot be written is a warning and a limitation (in `run-summary.json`, the HTML appendix and the other documents); the run still writes everything else. `run-summary.json` gains `ReportFiles` and `Parameters.Format`, and the appendix of the HTML report lists the new files and the formats used. No Office, COM automation, PowerShell module, Node, Python or download is needed: the files are Office Open XML written in PowerShell with `System.IO.Compression` (UTF-8 without a byte order mark, `[Content_Types].xml` first, a fixed time stamp, written to a temporary name and moved into place, every part checked to be well-formed before the file is written). Every tenant string is cleaned and escaped; the files hold no macros, embedded objects, images, external templates or fields other than a plain TOC field and page numbers, and the only hyperlinks are `https` addresses on Microsoft Learn (and the related tool named in the appendix). Real Word styles, repeated table header rows, rows that do not split, colored status cells that always carry the text (4.5:1 contrast), document properties and the en-US language, alt text on the deck's charts and tables, a title placeholder on every slide. The contents list of the Word report is a real TOC field that is already filled in; **Update Field** in Word adds page numbers. Findings, scores and every existing file are unchanged except `run-summary.json` (the new fields) and the appendix of `report.html` (a Report formats row and the new files). `tools/Test-OfficeReports.ps1` tests all of it without a tenant on both PowerShell editions (`-Format`, valid and safe packages, numbers that match the HTML report, hostile text, `-Redact`, empty and large data, one failing document, accessibility and contrast; `-OpenInOffice` also opens the files in Word and PowerPoint) and runs in CI. The framework document and deck in the repository gain training and usage content for the tool (a new chapter in the document and a "Tool training" section of 12 slides in the deck, with speaker notes), and their coverage figures are brought up to date (102 of 167 items, 104 with `-UseAdminModules`). The README troubleshooting table gains a row for Not verified findings caused by missing Power Platform API permissions (`EnvironmentManagement.Environments.Read` and `EnvironmentManagement.Settings.Read`).

  </details>
- **`report.html` shows one section at a time, with Next and Previous buttons and a bookmarkable address for each section.**

  <details>
  <summary>Details</summary>

  **One page per report section.** `report.html` now shows one section at a time instead of one very long page. The navigation bar keeps its place and links (Summary, Since last run, Start here, Roadmap, Accepted risks, Scorecard, Usage, Agents, Environments, All findings, Manual checks, Appendix, in that order; the optional ones appear as before), the open section is highlighted and marked with `aria-current`, and each page ends with a **Next topic** button at the lower right and a **Previous topic** button at the lower left that follow the navigation order (the last page has no Next button). The address holds the section (`report.html#scorecard`), so a section can be bookmarked, a reload keeps it and Back and Forward move between sections; links to a finding (`#f-F012`) or an area (`#area-4`) from Start here, the Roadmap, the Scorecard and the executive overview open the right section first and then scroll to the item. A new section starts at the top, focus moves to its heading when you use a Next, Previous or in-page link, and a screen reader hears the section name. The status, severity, owner and area filters and the search box stay on the All findings page, which holds every finding. Printing shows every section one after the other without the buttons, the report shows all sections stacked when JavaScript is off, smooth scrolling is turned off for reduced motion, and the buttons work in the light and dark themes and on narrow screens. The executive overview and the tenant drift report are unchanged. Findings, scores and the order and content of the sections are unchanged. `tools/Test-ReportPaging.ps1` tests the page structure without a tenant and runs in CI.

  </details>
- **Evidence tables show the owner's display name instead of an account ID.**

  <details>
  <summary>Details</summary>

  **Owner names in evidence tables.** When the evidence under a finding lists agents, apps or flows, the table now has an **Owner** column with the owner's friendly display name instead of an account ID. Tables that already had an `Owner` column of account IDs (stale and code apps, connector usage, orphaned assets, unused agents and flows) show the name there, and agent and flow tables that showed no owner (agent sharing, lifecycle, maker credentials, knowledge, triggers, access control and the flow definition scan) get `Owner` as the last column, matched from the inventory by name and environment (a name shared by resources with different owners in one environment is left blank). Finding 2.4 shows the environment creator's name in a new `CreatedBy` column. Names come from the Microsoft Graph lookup that already finds orphaned assets (`directoryObjects/getByIds`, batched, each account once per run, no new permission); an account without a display name shows its user principal name, and an unresolved account, `-SkipEntra` or a refused lookup shows the account ID, with a limitation (never a finding) when the lookup is refused. In `evidence\*.csv` the same tables add `OwnerId` (the account ID) as the last column, which the report hides; a script that read the account ID from `Owner` should read `OwnerId` now. Other evidence, check results and scores are unchanged. `tools/Test-EvidenceOwner.ps1` tests it without a tenant and runs in CI.

  </details>
- **Ten more governance checks, chosen from a gap analysis against Microsoft Learn guidance.**

  <details>
  <summary>Details</summary>

  **Ten more governance checks, chosen from a gap analysis.** The existing 167 checks were compared with current Microsoft Learn guidance, and each candidate had to be a documented recommendation, readable with the data and permissions the script already uses (or degrade to Not verified), not a duplicate, actionable and low risk of a false finding. Ten passed: **4.4 Environments with no effective data policy** (every environment against the scope of every data policy, not only the default environment; Fail when a production, sandbox or default environment is uncovered, Not verified when a policy scope cannot be read), **5.1 Conditional Access blocks legacy authentication** (Info or Pass, optional; security defaults are not read), **6.6 Storage Shared Access Signature (SAS) IP rule** and **Storage SAS call logging** on production environments (Info or Pass, optional; read from the environment settings call that already runs), **8.4 Flow run resubmission by other users restricted** and **15.1 Add-on capacity allocation limited to admins** (tenant settings from the call that already runs; Info or Pass, optional), **8.5 Secret-reading flow actions without secure outputs (heuristic)** (Azure Key Vault Get secret and Dataverse RetrieveEnvironmentVariableSecretValue actions in flow definitions whose Secure outputs is off; secret values are never read), **8.6 Flows** and **11.7 Agents calling endpoints over unencrypted HTTP (heuristic)** (static `http://` addresses; only the host is recorded) and **3.9 Assets in trial environments** (standard trials are deleted after 30 days and cannot be backed up). No new permission, sign-in or API call is needed, the checklist items 8.4, 8.5, 11.7 and 15.1 now have an automated finding (102 of 167, or 104 with `-UseAdminModules`), and every new finding has Why, Learn and owner rules and a README entry and table row. Considered and left out, with the reason, in the pull request: for example Customer Lockbox (no documented read API), the Dataverse MCP server and TDS endpoint features (no documented setting to read), block unmanaged customizations (preview, and it stops Copilot Studio publishing), the computer use allow lists (meaning of an empty list not documented) and admin connection inventories (endpoint and shape not documented). `tools/Test-GovernanceChecks.ps1` tests all ten without a tenant (pass, gap, Not verified and evidence shape) and runs in CI. Existing checks and scores are unchanged.

  </details>
- **A one-row-per-check reference table lists every automated check with what it evaluates, the recommended setting and a Learn link.**

  <details>
  <summary>Details</summary>

  **Check reference table.** The README ("All checks at a glance") and the new `docs/check-reference.md` list all 178 automated checks in 18 areas (177 when this table was first added; the AI feature settings finding 9.6, below, made it 178), one row each, with what the check evaluates, the recommended setting and a Microsoft Learn link. The text lives in `docs/check-reference.csv` and the Learn links come from the README entries under "What it checks"; `tools/Export-CheckTable.ps1` builds both tables from them, and `-Check` (run in CI) fails when a table is out of date or a check is missing from the CSV or the README. `-CheckLinks` requests every Learn link. No check behavior changed.

  </details>
- **The About text suggests contacting your Microsoft Customer Success Account Manager to review the findings with a Cloud Solution Architect.**

  <details>
  <summary>Details</summary>

  **Suggested next step in the report's About text.** The About dialog and the card at the bottom of every page (including the executive overview and drift report) now suggest contacting your Microsoft Customer Success Account Manager (CSAM) to schedule a review of the findings with a Microsoft Cloud Solution Architect (CSA), and say the script itself remains an unsupported personal project. The sample report carries the same text; `-Redact` output is unchanged.

  </details>
- **A new executive overview page gives leaders the overall risk level and how many fixes are urgent or high risk.**

  <details>
  <summary>Details</summary>

  **Executive overview (`executive-overview.html`).** Every run now writes a short page for leadership with the overall risk level (Critical, High, Moderate, Low, or Not rated) and how many of the recommended fixes are urgent (Critical severity) or high risk (High severity), with their share of all fixes, a split into failed and partly met controls, the most important fixes (each linked to its finding in the report), the urgent and high-risk fixes by suggested owner role and effort, the areas that hold most of them, the 30/60/90-day plan counts, and a trend when earlier runs exist. The risk level is the worst open gap: Critical when an urgent control fails, High when an urgent control is only partly met or a high-risk control fails, Moderate when a high-risk control is only partly met or a medium-risk control fails, otherwise Low. Findings that share a root cause count once, as in Fix these first. The level and counts are also in `run-summary.json` (`Risk`).

  </details>
- **A tenant configuration drift report combines the statistics of earlier runs of the same tenant, with no baseline parameter.**

  <details>
  <summary>Details</summary>

  **Tenant configuration drift report (`drift-report.html`, `drift-history.csv`, `drift-changes.csv`).** At the end of each run the script looks next to the output folder for earlier runs of the same tenant and, when it finds one or more, combines their statistics with the latest ones: an at-a-glance comparison with the previous run and the first run, charts and a table of the maturity score, risk level and fixes of every run, controls that got worse, improved, were resolved or changed value, changes to rows of the tenant settings snapshot, data policies, admin role members, Conditional Access policies, cross-tenant connections, environment groups, environment settings, Dataverse environment security settings, guest access, sharing limits and solution checker enforcement, environments and agents added, removed or changed, controls that were fixed and slipped back, the governance KPI trend, a maturity heat map of the 18 areas, and every change between consecutive runs. Runs of another tenant, runs made with `-Redact`, runs dated after this one and folders that cannot be read are left out and listed. A change in scope (skip switches) or script version is noted, and a control that could not be read in one of the two runs is a coverage change, not drift. Earlier runs are only read. `run-summary.json` gains a `Drift` block.

  </details>
- **`-HistoryPath`, `-MaxHistoryRuns` and `-SkipDrift` control where earlier runs are found and how many are used.**

  <details>
  <summary>Details</summary>

  **`-HistoryPath`, `-MaxHistoryRuns` (default 24) and `-SkipDrift`.** `-HistoryPath` names the folder that holds earlier runs (default: the folder that contains the output folder), `-MaxHistoryRuns` limits how many of the most recent earlier runs are used, and `-SkipDrift` turns the drift report off. The executive overview is always written.

  </details>
- **With `-Redact`, the executive overview and the drift report are redacted like every other file.**

  <details>
  <summary>Details</summary>

  With `-Redact`, the executive overview and the drift report are redacted like every other file: the names in earlier runs are registered and replaced before anything is written, the earlier wording of a changed value and the history folder path are not shown, and the post-write redaction check scans the new files too.

  </details>
- **The navigation bar of the report links to the executive overview and the drift report, the executive summary points to them, and the appendix lists the new files.**
- **Consistent personal-project, support, warranty, informational-use, and trademark notices in the README, standalone script, generated HTML, and sample HTML.** Existing licensing terms are unchanged.
- **`-ExceptionsPath` records accepted risks with a reason, an owner and an expiry date; they leave the score but stay visible.**

  <details>
  <summary>Details</summary>

  **Accepted risks (`-ExceptionsPath`).** Pass a CSV or JSON file of exceptions (`Id`, optional `Title`, `Reason`, `Owner`, `ApprovedBy`, `Approved`, `Reviewed`, `Expires`) and a matching Fail or Warning becomes **Accepted**: it leaves the score, Fix these first and the roadmap, and stays listed in a new **Accepted risks** report section, in `accepted-risks.csv`, in `findings.csv` and `findings.json` (`AcceptedFrom`, `AcceptedReason`, `AcceptedOwner`, `AcceptedApprovedBy`, `AcceptedExpires`) and in `run-summary.json`. Expired and invalid rows never apply, and a finding whose acceptance lapses is open again. The summary always states how many accepted risks are Critical or High. `-BaselinePath` lists newly accepted gaps as "Risks accepted" (not as resolved) and shows a lapsed acceptance as "got worse". See "Accepting a risk" in the README and `docs/exceptions-template.csv`.

  </details>
- **Finding 1.5 checks that every accepted risk has an owner, an expiry date and a recent review.**

  <details>
  <summary>Details</summary>

  **Finding 1.5, Exception register (accepted risks).** With `-ExceptionsPath`, checklist item 1.5 is no longer manual: it is a Warning when an active exception has no owner or expiry date, is expired or invalid, or was last approved or reviewed more than 90 days ago.

  </details>
- A **Accepted risks** governance KPI and an **Accepted risk** status chip, filter, legend entry and scorecard count.
- **`-Redact` replaces names, accounts, IDs and URLs with consistent pseudonyms in every file, then scans the folder for anything that survived.**

  <details>
  <summary>Details</summary>

  **`-Redact` share-safe mode.** One switch produces the same report and exports with names, accounts, IDs and URLs from the tenant replaced by consistent pseudonyms (`Environment 001`, `Agent 001`, `App 001`, `Flow 001`, `Site 001`, `Policy 001`, `User 001`, `user001@redacted.example`), so a report can go to a vendor, into a support case or into a blog post without exposing the tenant. The same real value gets the same pseudonym in `report.html`, every CSV, `findings.json`, `run-summary.json`, `api-log.csv`, `usage-*.csv` and `evidence\*.csv`; the customer name, tenant ID and domain, run-by user, Dataverse, SharePoint and Power Pages URLs and all GUIDs are replaced too. The checks, scores, counts, rankings and charts are unchanged because only the output is redacted, and pseudonyms are numbered in sorted order, never derived from the real value. After writing, the script scans the output folder for anything it registered (and for stray emails, GUIDs and tenant hosts), warns and records a limitation if a value survived, and prints a `Redaction check` line. The report cover and footer say the output is redacted and `run-summary.json` has `"Redacted": true`. A name that is an ordinary word (for example an environment called `Production`) is left alone, and so is a placeholder host with no dot that is an ordinary word (an agent HTTP request to `dataverse`, which would otherwise replace the word everywhere). A redacted run should not be used as `-BaselinePath` for an unredacted run, but a redacted run can compare against an unredacted baseline.

  </details>
- **`-RedactionMapPath` writes a private map from the pseudonyms back to the real values.**

  <details>
  <summary>Details</summary>

  **`-RedactionMapPath`** (with `-Redact`) writes a CSV that maps each pseudonym back to the real value for un-redacting later. It refuses a path inside the output folder, warns that the file holds the real names, and nothing is written unless the parameter is supplied.

  </details>
- **`PPCS-Checklist.csv` is now in the repository, and the script carries its own compressed copy.**

  <details>
  <summary>Details</summary>

  **`PPCS-Checklist.csv` is now in the repository, and the script carries its own copy.** The script reads the checklist for its manual-checks list, coverage and default severities, but the file was never committed, so a fresh clone ran without it and silently lost them. It now ships with the script (167 items in the framework's 18 areas), and a compressed copy is built into `Invoke-PPCSReview.ps1` so a script copied on its own still has it. A CSV next to the script (or `-ChecklistPath`) overrides the built-in copy. The appendix and `run-summary.json` record which source was used.

  </details>
- **`tools/Export-Checklist.ps1` rebuilds the checklist CSV and the built-in copy from the framework document.**

  <details>
  <summary>Details</summary>

  `tools/Export-Checklist.ps1` rebuilds the CSV and the built-in copy from the framework document (ASCII and US English, identical output on PowerShell 7 and Windows PowerShell 5.1) and cross-checks item counts against the document's own summary table.

  </details>
- **`tools/Test-Checklist.ps1` fails when the CSV is missing, differs from the framework document, differs from the built-in copy, or lacks a check ID that the script reports.**
- **`.github/workflows/validate.yml` runs the parse (both PowerShell editions), lint, README coverage and checklist checks on every push and pull request.**
- **If neither checklist copy can be read, the run warns and records it in the report's limitations instead of only a console line.**
- **Links to the independent Agent Governance Navigator in the report and the README (a link only: nothing is copied or contacted).**

  <details>
  <summary>Details</summary>

  **Related tools links** to the independent [Agent Governance Navigator](https://akadrno.github.io/agent-governance-navigator-site/) by akadrno, in the report's About dialog and footer, the roadmap, the agent risk register and the appendix, plus a Related tools section in the README. Link only: the repository has no published license, so nothing is copied, and the report never contacts the site.

  </details>
- **Every finding now names a suggested owner role and an effort level.**

  <details>
  <summary>Details</summary>

  **Owner routing and hand-off.** Every finding now carries a suggested owner role (Power Platform admin, Microsoft 365 / AI admin, Entra / identity admin, Security and compliance, Environment admin, Maker or asset owner, Governance lead) and an effort level (Quick win, Policy or process change, Project), from a rules table modeled on the Why rules, with a default for every check. They show on each finding card, in Fix these first and in the roadmap, the findings list has an Owner filter, and they are appended as `OwnerRole` and `Effort` to `findings.csv` and `findings.json` and as `Suggested owner` and `Effort` to `findings-register.csv` (the blank `Owner / date` column is unchanged).

  </details>
- **`owner-outreach.csv` lists each asset owner with their at-risk assets and a recommended action, so an admin can notify makers.**

  <details>
  <summary>Details</summary>

  **`owner-outreach.csv`:** one row per asset owner with their at-risk assets (type, name, environment and reasons such as maker credentials, no authentication, sharing with the entire tenant, a deleted or disabled owner, or dormant) and a recommended action, so an admin can notify makers. Assets with no usable owner are grouped in a clearly labeled `No owner` row.

  </details>
- **`workitems-azure-devops.csv` and `workitems-jira.csv` turn the open gaps into work items you can import into a tracker.**

  <details>
  <summary>Details</summary>

  **`workitems-azure-devops.csv` and `workitems-jira.csv`:** the open Fail and Warning findings as work items for CSV import, with severity mapped to each tool's priority scale and a description that carries the value, recommendation, why, suggested owner, effort and Microsoft Learn links.

  </details>
- **`-SkipHandoff`** turns off the three hand-off files; the owner and effort columns are still written.
- **Dataverse team counts, and the members of every team (finding 6.2).**

  <details>
  <summary>Details</summary>

  **Dataverse team counts and membership (6.2).** Two new findings read the teams in each scanned environment: team counts by environment (owner teams, Microsoft Entra security group teams, Microsoft 365 group teams, access teams, default teams, team memberships, teams with no members and the largest team) and member counts for every team with its type, whether it includes guests, the admin, maker and transcript roles it holds, its business unit, its administrator (marked when that is a person whose account is disabled; the built-in SYSTEM and INTEGRATION accounts and application users are never marked) and its Microsoft Entra group ID. Counts that are only a floor carry a plus sign, access teams are counted but never listed, and a team list capped by the new **`-MaxTeamsPerEnvironment`** (default 500) is labeled Sample. Teams that hold an administrator, maker or transcript role are always read in full.

  </details>
- **Finding 6.2 fails or warns when a default team, or a team with guest members, holds an administrator or build role.**

  <details>
  <summary>Details</summary>

  **Finding 6.2, Teams that hold administrator or build roles.** Fail when the default team of a business unit holds System Administrator in a production or default environment; Warning for a default team with System Customizer or a build role, and for a team with an enabled guest member that holds an administrator role or (in production) a build role; other teams that hold these roles are listed as Info. Pass when none does, and Not verified when the roles of teams cannot be read. Two new environment profile signals follow from it: a default team that holds an administrator or build role (12 points) and a team with guest members that holds one (8 points).

  </details>
- **More Dataverse governance checks: business units, column security, audit retention, agent author roles, application users, service endpoints and more.**

  <details>
  <summary>Details</summary>

  **More Dataverse governance checks:** business unit structure (6.2), column security profiles and secured columns (6.3), audit retention and access logging (6.4, the period is forever, a number of days, or not set), who holds the agent author roles (9.8), application users and the roles they hold (5.4), Dataverse service endpoints and webhooks (8.6, shows the destination host only; Microsoft-managed platform endpoints such as Managed Data Lake have no address and are listed but not counted), environment variables that may hold secrets as plain text (5.10, names and types only, values are never read, and names that end in endpoint, URL or ID are skipped) and solutions that use the default publisher (13.1). Checklist items 6.2 (teams and business units), 6.3 (column security) and 16.3 (retention and deletion, covered by the 6.4 and 6.5 retention findings) are no longer manual-only, and items 5.10 (secrets) and 9.8 (maker permissions) now have findings of their own.

  </details>
- **Transcript deletion jobs.** The conversation transcript retention finding (6.5) has a `DeletionJob` evidence column that shows the recurring bulk delete jobs targeting conversation transcripts: state, what they delete and when they run next.
- **New Learn references for teams, group teams, business units, column security, bulk delete, webhooks, application users and solutions, with Why, Learn and owner rules for every new finding.**
- **New read-only Microsoft 365 Copilot checks read the Cloud Policy settings, limited mode in Teams meetings and enhanced personalization.**

  <details>
  <summary>Details</summary>

  **Microsoft 365 Copilot admin settings (2.3, 9.6).** New read-only Microsoft Graph checks read the Copilot Cloud Policy settings for web search (9.6), Designer image generation, Copilot access to the open file for users without a Copilot license, Copilot Chat pinning and Admin Copilot (`GET /beta/copilot/admin/policySettings/{id}`), plus limited mode for Copilot in Teams meetings (`/v1.0/copilot/admin/settings/limitedMode`) and enhanced personalization, which is Copilot memory (`/beta/copilot/settings/people/enhancedpersonalization`). Each is Info with the configured value, or "Not configured" with a "Recommended" action, and never a gap. A setting that only a group-level Cloud Policy configures (HTTP 422), a failed read, or an answer without the documented `value` is Not verified and never read as "not configured", and when all seven reads fail one Not verified finding stands for all of them, and when all five Cloud Policy reads fail the same way while the other two work, one finding stands for the five. They need the delegated permissions `CopilotPolicySettings.Read`, `CopilotSettings-LimitedMode.Read` and `PeopleSettings.Read.All`.

  </details>
- **Copilot Credits spending policies and Copilot Cowork access (finding 15.2): who can use Cowork, with which limits and alerts.**

  <details>
  <summary>Details</summary>

  **Copilot Credits spending policies and Copilot Cowork access (15.2).** Five findings read the Microsoft 365 spending policies and their services, groups and alerts: an inventory of the policies; **Copilot Cowork access**, because a spending policy that selects Cowork is what grants access to it, however small the credit limit is (available to every user in the tenant with a "Recommended" action, to the members of named security groups, or to nobody; a group can contain everyone, so the groups are listed to confirm); **Spending policies with no monthly limit**, a Warning only when an enabled policy can bill pay-as-you-go and has no monthly limit; **Spending policy alerts**; and the tenant **Copilot Credits balance**. Services, groups and alerts are read for the first 100 enabled policies, and a partly read tenant is labeled Sample. A service list that is empty, or whose rows lack the service ID or state, counts as not read; only an HTTP 404 `itemNotFound` on the alert setting means "no alert" (any other failure is Not read); the credit balance shows only the quantities the service returns, never an omitted one as zero; and an empty policy list is reported as "returned none" rather than as proof. The Start here row **Spend controls** rolls up every 15.2 finding, so these count in it too. Needs the delegated permissions `CopilotCostManagement-Policy.Read.All`, `CopilotCostManagement-Assignment.Read.All` and `CopilotCostManagement.Read.All`, which might not appear in the Microsoft Entra admin center permission picker yet (Microsoft Learn describes consent by scope name). An exception for `15.2` with a blank `Title` also covers the new Warning.

  </details>
- **Two findings read the Microsoft 365 agent catalog and its pending requests (finding 1.7).**

  <details>
  <summary>Details</summary>

  **Microsoft 365 agent catalog (1.7).** Two findings read the catalog behind the Agents page of the Microsoft 365 admin center (`GET /v1.0/copilot/admin/catalog/packages`, up to 50 pages): agent packages by type, how many are blocked, and how many external, shared and custom packages are available or deployed to all users (the evidence lists them with the widest reach first, and Microsoft-built agents are only counted), and the packages with a pending user request. Needs `CopilotPackages.Read.All`, a role such as AI Administrator and a Microsoft Agent 365 license.

  </details>
- **Finding 18.9 counts Copilot license seats purchased, assigned and not assigned, including bundles such as Microsoft 365 E7.**

  <details>
  <summary>Details</summary>

  **Microsoft Copilot licenses (18.9).** Counts the license SKUs whose service plans include `M365_COPILOT_APPS`, `M365_COPILOT_TEAMS` or `M365_COPILOT_BUSINESS_CHAT` (so bundles such as Microsoft 365 E7 are found), with seats purchased, assigned and not assigned per SKU. Seats are per SKU, a person with two SKUs is counted twice, and the count is never used to decide who can use Cowork.

  </details>
- **`-SkipM365Copilot` turns off the Microsoft 365 Copilot checks.**

  <details>
  <summary>Details</summary>

  **`-SkipM365Copilot`** turns off the Microsoft 365 Copilot checks; `-SkipEntra` turns them off too, and they do not run with `-AuthMethod Token`, which has no Graph token. Missing permissions give one Not verified finding per data source, never a guess. Optional settings stay Info; the not-verified results for 2.3, 9.6, 1.7 and 18.9 are Medium severity, while spend control (15.2) stays High, as in the checklist.

  </details>
- **`-UseAdminModules` opts in to two checks that only a PowerShell module can read: self-service purchase and the Copilot policies in Teams.**

  <details>
  <summary>Details</summary>

  **`-UseAdminModules`** (opt-in) reads two things that have no Microsoft Graph endpoint, through PowerShell modules that must already be installed: self-service purchase with the `MSCommerce` module (**15.7**, also covering 2.7; Pass when Disabled or OnlyTrialsWithoutPaymentMethod for the Copilot, Power Apps, Power Automate and RPA products, otherwise Info with a "Recommended" action) and the `Copilot` value of every Teams meeting and calling policy with the `MicrosoftTeams` module (2.3). Each module signs in on its own and the script never installs a module, changes a setting or signs a module out. The Teams module must be connected to the tenant under review, and a module that returns the `Copilot` value for some policies but not others gives a Sample result that says which, plus a limitation. The MSCommerce module has no tenant parameter, so the report lists that as a limitation. The switch shows in the appendix Run parameters as Admin modules (opt-in), never as a skipped step.

  </details>
- **Every new Microsoft 365 Copilot finding has Why, Learn and owner rules, with a new owner role, Microsoft 365 / AI admin.**

  <details>
  <summary>Details</summary>

  Why, Learn and owner rules for every new Microsoft 365 Copilot finding, which use the new suggested owner role **Microsoft 365 / AI admin**, and new Learn references for the Copilot admin center, web search, Cowork access and governance, Copilot Credits, the Cost Management API, personalization and memory, Teams Copilot policies, the agent catalog, self-service purchase and Copilot licenses.

  </details>
- **In `-Redact` mode, spending policy names, Teams policy names, security group names, agent names and publishers from the new evidence tables are replaced (`Policy 001`, `Security group 001`, `Agent 001`).**
- **`docs/blog-post.md`, a blog post that walks through what version 2.2.0 adds, listed in the README repository contents.**
- **Finding 9.6 lists the Copilot and AI feature settings of each environment, from a call the script already makes.**

  <details>
  <summary>Details</summary>

  **AI feature settings in environments (finding 9.6).** The environment management settings call that the script already makes for each Dataverse environment (`GET environmentmanagement/environments/{id}/settings`, a preview operation of the Power Platform API) returns 33 properties, and the script read 11 of them (conversation audit logging, connected agents, code interpreter, computer-use credentials and shared machines, code apps, public non-production Power Pages sites, and the four Storage SAS settings of finding 6.6). The script now also lists the 17 documented Copilot and AI feature settings of Power Apps (6), Dynamics 365 Customer Service (2) and Power Pages (9) in a new informational finding, one evidence row per environment and setting, so you can see where each AI feature is on or off. It is an inventory with a "Recommended" action and no pass or fail, because each customer decides which AI features to turn on. There is no new call, permission or token: the finding reads the answer the other settings findings already use, and a setting the service does not return is left out (with a limitation when no environment returns any). The computer-use app and website allow lists, the Power Pages non-production exemptions and the Storage SAS settings (finding 6.6) are not part of this finding. `tools/Test-EnvironmentSettings.ps1` tests it without a tenant and runs in CI. The check reference now lists 178 automated checks.

  </details>

### Changed

- **The Advisor step tells the console what it is doing, so a long run no longer looks stuck.**

  <details>
  <summary>Details</summary>

  **The Advisor step tells the console what it is doing.** A customer reported that the run looked stuck at `Checking: Advisor recommendations`. The step reads every Advisor recommendation, then the resources behind each one (all pages, one call after another), which can take several minutes in a large tenant, and a throttled call (HTTP 429, Retry-After up to 2 minutes, up to four retries) used to wait without a word. The console now prints a note when the step starts, the number of recommendations found, one line per recommendation with a counter, its resource count and a running total (`Advisor: recommendation 2 of 12 (<name>): reading 212 resource(s); 640 read so far, 1m 05s elapsed...`), a line for each extra page of a long list, and a completion line with the totals and the elapsed time. It also says when a call fails or is denied (HTTP 401 or 403), when a list is cut at the 100-page limit, and that the run continues; those findings are Not verified or reported without their resource list, as before. Every retry wait, in every step, is now announced (`HTTP 429, the service is throttling requests; waiting 30 s before retry 2 of 4.`) and counts down in `still waiting` lines every 10 seconds. A single request that is in flight cannot print anything until it returns. The lines use the information stream like the script's other notes, show scenario names only (shortened, control characters removed), and never show a token, a query string, a URL or an environment, app or user name. `Invoke-Api` gains an optional `-Activity` label for this. Findings, scores, evidence and every output file are unchanged. `tools/Test-AdvisorProgress.ps1` tests it without a tenant and runs in CI.

  </details>
- **`-OpenReport` opens every page the run wrote:** `report.html`, the executive overview and, when it was written, the drift report. The console also prints the path and a one-line summary of each.
- The repository is now **PowerPlatformGOVerview**. The README uses the new name and ZIP download folder; `Invoke-PPCSReview.ps1` and its commands are unchanged.
- **Roadmap status pills are now aligned in a fixed-width column on the right of each item, so they line up in every column of the 30/60/90-day roadmap.**
- **Optional features stay optional: Managed Environments, environment routing and the admin digest are Info, never a gap.**

  <details>
  <summary>Details</summary>

  **Optional features stay optional.** Finding 3.1 no longer fails an unmanaged default environment: it is Info with a "Recommended" action, and a Warning only when the default environment holds more assets than `-DefaultEnvironmentAssetWarnThreshold`. Environment routing (3.6) and the weekly admin digest (14.3) are Info when off, because both need Managed Environments.

  </details>
- **Finding 3.8 no longer counts developer environments, which Microsoft's security group guidance does not cover.**
- **Checklist item 18.8 (Power Pages sites without traffic) is now High in both the item table and the summary table.**

  <details>
  <summary>Details</summary>

  The framework document rated checklist item 18.8 (Power Pages sites without traffic) Medium in its item table but counted it High in its own summary table. It is now High in both, matching the Microsoft Advisor recommendation's own High severity and the High rating of its agent counterpart (18.7). The 18.8 finding takes High severity.

  </details>
- **The README now says that if no checklist copy can be read, findings that set no severity of their own default to Medium.**
- **Administrator, maker and transcript viewer counts now include people who hold the role through a team.**

  <details>
  <summary>Details</summary>

  **Administrator, maker and transcript viewer counts include teams.** Finding 6.1 now counts each interactive System Administrator once, including enabled members of teams that hold System Administrator, so an environment can rate higher than before (same thresholds: Warning above 5, Fail above 10). The evidence gains `Via` (Direct or Team) and `Team` columns, and the environment profile's System Administrators count is the same per-person count. Exceptions matched on the 6.1 title now also cover administrators who hold the role through a team. Finding 3.3 now lists people who hold Environment Maker or System Customizer through a team in production environments (`Via` and `Team` columns), and the transcript viewer list (6.5) gains a `Members` column with the number of people in each team. When teams or their members cannot be read in full, a 6.1 or 3.3 result that would have been Pass is reported as Not verified, and a Fail or Warning says "at least".

  </details>
- **With `-Redact`, team, business unit and similar names in the new evidence tables are replaced.**

  <details>
  <summary>Details</summary>

  In `-Redact` mode, the names of teams that hold the Bot Transcript Viewer role are pseudonymized as `Team 001` instead of `User 001`, and teams, business units, team administrators, column security profiles, environment variables, solutions, publishers, service endpoints and their destination hosts are redacted in the new evidence tables.

  </details>
- **The retry wait for server errors (HTTP 5xx) is skipped for the optional team and Dataverse reads that have a fallback, so a refused call falls back at once instead of waiting through four retries.** Throttling (HTTP 429) is still retried.
- **The Not verified hint for Microsoft Graph 403 now names the Copilot-specific permissions and `-SkipM365Copilot`, and the `-AuthMethod Token`, `-SkipEntra` and Parameters texts say they cover the Microsoft 365 Copilot checks too.**
- **Documentation brought up to date: `-ClientId` is optional, the coverage count is current and two moved Learn links are fixed.**

  <details>
  <summary>Details</summary>

  Documentation brought up to date. `-ClientId` is described as optional (the help, the Parameters table and a new README section on using your own app registration, which needs Allow public client flows and delegated permissions on every resource the script reads). The README now says how many checklist items have an automated finding (98 of 167, or 100 with `-UseAdminModules`, when this was written, and it said about 90 before; the ten governance checks above raised it to 102 and 104), lists the accepted risks step and the accepted risks KPI, notes that the sample report was generated by version 2.1.0, and adds the sample report to the repository contents. CONTRIBUTING explains how to test a check without a tenant and when to update the coverage count. Two Microsoft Learn links that had moved were updated.

  </details>

### Security

- **Agent topics and flows no longer leak credentials in URLs: only the host and port are recorded.**

  <details>
  <summary>Details</summary>

  **Agent topics and flows no longer leak credentials in URLs.** The host lists in the agent HTTP request, knowledge source and flow external-host evidence (and the SharePoint site list) took everything up to the first `/`, so `https://user:password@host/` was recorded as `user:password@host` and `https://host?code=secret` as `host?code=secret`, in `report.html`, the evidence CSV files and `findings.json`. Only the host and port are recorded now.

  </details>
- **A maker can no longer stall the review with a topic full of blank lines.**

  <details>
  <summary>Details</summary>

  **A maker can no longer stall the review with a topic full of blank lines.** The secret scan and the HTTP URL scan of agent topic YAML started with `^\s*`, which re-scans every following blank line from every line start: 10,000 blank lines took about 22 seconds and 20,000 about 90 seconds. They now use `[ \t]*`.

  </details>
- **Look-alike hosts no longer hide outside destinations.**

  <details>
  <summary>Details</summary>

  **Look-alike hosts no longer hide outside destinations.** Check 8.6 treated any host that contained `azure`, `teams`, `graph` and similar words (`azure-exfil.attacker.net`) as Microsoft, and the knowledge-source scan skipped any host that contained `schema` and counted `evilsharepoint.com` as SharePoint. Hosts are now matched on whole domain labels.

  </details>
- **The access token only goes where it should.**

  <details>
  <summary>Details</summary>

  **The access token only goes where it should.** `Invoke-Api` refuses an address that is not `https` on the Power Platform API, BAP, Graph or a Dataverse (Dynamics 365) host, and follows a next link only on the same host and port. A refusal is logged and a next link that is ignored adds a limitation.

  </details>
- **Every HTML page carries a Content-Security-Policy.**

  <details>
  <summary>Details</summary>

  **Content-Security-Policy on every page.** `report.html`, `executive-overview.html` and `drift-report.html` carry a policy that allows the report's own two scripts (by hash) and blocks every other script, request, frame, image, font, object and form. The chip class names in the report are encoded as well.

  </details>
- **`-TenantId` and `-ClientId` are validated** (a domain or ID, and a GUID), because they are placed in the sign-in address. `-AccessToken` on the command line now prints a warning (use `PPCS_ACCESS_TOKEN`).
- **`-Redact` also redacts the `ExternalHosts` evidence column** (hosts that flows call).
- **New `SECURITY.md` and `docs/security.md`, a pinned CI checkout action and Dependabot.**

  <details>
  <summary>Details</summary>

  **Repository.** New `SECURITY.md` and `docs/security.md` (threat model, what is written to disk, redaction limits, residual risks), `.github/dependabot.yml`, the workflow's checkout action pinned to a commit with credentials not persisted and PSScriptAnalyzer pinned to a version, `exceptions*.csv` and `redaction-map*.csv` in `.gitignore`, and one agent name in the sample report that resembled a customer name replaced with a made-up one.

  </details>
- **`tools/Test-Security.ps1`** (runs in CI on both PowerShell editions) writes reports from hostile made-up data and checks all of the above without a tenant.

### Fixed

- **Finding 18.6 no longer ends in an unexplained HTTP 403, and failed calls show the service's own error.**

  <details>
  <summary>Details</summary>

  **Finding 18.6 no longer ends in an unexplained HTTP 403, and failed calls say why.** Two causes. First, the script showed only the generic .NET message (`Response status code does not indicate success: 403 (Forbidden)`) for a refused call, so the service's own answer never reached the finding or `api-log.csv`: the error body is now read from `ErrorDetails` (PowerShell 7 and Windows PowerShell 5.1) and, when that is empty, from the response itself (a `WebResponse` stream or an `HttpResponseMessage`), parsed (Power Platform API, Microsoft Graph, Dataverse, Microsoft Entra ID and problem-document shapes) and shown as `HTTP 403 Forbidden - InsufficientDelegatedPermissions: Application missing required delegated permissions: <name>`; an empty body says so (`The service returned no error details`, plus the `x-ms-error-code` header and the error of a `WWW-Authenticate` challenge when present, never its claims). The text is one line of at most 400 characters, control characters are removed, and anything that looks like a token, a JWT, a bearer value, a signed address or a query string is replaced before it is shown, logged or put in a finding; `-Redact` still applies in every file. A Not verified finding for a refused Power Platform API call now has an actionable Recommendation: the missing permission is named, with the steps (add it under Power Platform API delegated permissions, grant admin consent, run the script again to get a new token, and supply your own app registration when the default client is in use), or, when the service names nothing, the role and consent to check. When any call was refused, the Limitations list the delegated permissions that the token of the run carried. Second, the entitlement insight call behind 18.6 (`GET licensing/entitlements/MCSMessages/resources`) is marked deprecated in the Power Platform API reference, has no delegated permission in the permission reference, and is reported by Microsoft sample code to answer HTTP 403 with an empty body to app registrations that have consent. When the call is refused (HTTP 401, 403 or 404), the script now requests the documented **Copilot Credit usage report** (`POST copilotstudio/licensing/reports/FeatureDetailsPerResource`, public preview: submit, wait for the interval the service asks for, download the JSON file) and reads 18.6 and 18.7 from it. It needs a signed-in user with the Global Administrator, Power Platform Administrator or Dynamics 365 Administrator role. The report address from the service is followed only on the Power Platform API host and only for a report operation or file, the request is sent once and never retried, a file without numeric credit columns is refused, and any failure leaves 18.6 and 18.7 Not verified with the answer of each route. **`-SkipCreditReport`** turns the fallback off. A run where the older call works is unchanged (the findings, lists and limitations are identical). The README gains a **Permissions and consent** section (every call group, its permission or role and the findings that depend on it) and a **My app registration still gets 403** checklist. `tools/Test-ApiFailures.ps1` tests all of it without a tenant on both PowerShell editions and runs in CI. The live behavior of the usage report was not checked against a tenant by this change.

  </details>
- **The Advisor step no longer reports a tenant-level recommendation as a failed call.**

  <details>
  <summary>Details</summary>

  **The Advisor step no longer reports a tenant-level recommendation as a failed call.** Some Advisor recommendations apply to the whole tenant instead of to individual resources (for example `MissingCatchAllEnvironmentRoutingRuleForPPAC`, a missing catch-all environment routing rule). Their resources call answers HTTP 400 `Recommendation '<name>' does not support resource listing.`, and the step counted that as a failed resource call, printed `the resource call failed (HTTP 400)` and ended with `; N resource call(s) failed`, which made an expected answer look like a problem. The recommendation payload documents no field that tells the two kinds apart (only `scenario` and `details.resourceCount`), so the step still makes the call and recognizes the answer: HTTP 400 and a message that contains `does not support resource listing`, matched without regard to case after the JSON escapes (`\u0027` for an apostrophe) are decoded. The step now prints one line (`Advisor does not list resources for this recommendation, which is expected for a tenant-level recommendation; nothing more to read.`), counts such recommendations apart in the completion line (`; 1 recommendation has no resource list`), keeps the recommendation's 2.6 finding with the same status (Warning when Advisor reports resources, Pass when it reports none) and gives it a recommendation that points to the Actions page in the Power Platform admin center and a detail that says it has no per-resource list. Any other HTTP 400, a 401, 403 or 5xx answer, a timeout or a cut-short list is still reported as a failure or an incomplete list, exactly as before. The call stays in `api-log.csv` as it happened, no limitation is added, and the findings, evidence, scores and Advisor data of every other recommendation are unchanged. `tools/Test-AdvisorProgress.ps1` covers it without a tenant.

  </details>
- **The inventory no longer fails at random on PowerShell 7.**

  <details>
  <summary>Details</summary>

  **The inventory no longer fails at random.** The Resource Query service rejects a clause unless `$type` is its first property (`KQLOM format is wrong or it cannot be null`), and the script built its clauses from plain hashtables, which do not keep their key order. On PowerShell 7 the order changes from one run to the next, so most runs lost every inventory call (environments, agents, apps, flows, sites, connectors) and reported almost everything as not verified; on Windows PowerShell 5.1 the order is fixed and always wrong. The clauses are now ordered, so `$type` always goes first on both editions.

  </details>
- **The Dataverse checks no longer switch off without a word when the environment API is refused.**

  <details>
  <summary>Details</summary>

  **The Dataverse checks no longer switch off without a word.** Each environment's Dataverse URL came only from the environment management API. For sign-ins that API refuses (HTTP 403), no environment had a URL, so every Dataverse check was skipped and nothing in the report said so. The URL is now read from the BAP environment list when the environment management API gives none (not with `-SkipLegacyApis`), and the report records it. When no environment has a Dataverse URL at all, the report now says the Dataverse checks did not run.

  </details>
- **The report's navigation bar no longer shows a horizontal scrollbar.**

  <details>
  <summary>Details</summary>

  The report's navigation bar no longer shows a horizontal scrollbar. The section links wrap onto centered rows when they do not fit on one line (a run with a baseline, usage, agents and accepted risks needs about 1250 px), About and Print stay together at the right, and on narrow screens the bar is no longer sticky and the buttons sit centered below the links. The sample report in `docs/sample-report` has the same change.

  </details>
- **`-BaselinePath` comparison now works on Windows PowerShell 5.1.** That edition returns a JSON array as one object, so every finding was read as a single row and the "Since the last run" lists were wrong.
- **Findings 4.6 and 4.7 now treat a connector that is not listed in a policy as Blocked when the policy's default group is Blocked, instead of reporting it as not blocked.**
- **Finding 4.6 no longer treats custom connector URL patterns as HTTP endpoint filtering.** It reads HTTP endpoint filtering rules when the policy data includes them and reports Warning, not Fail, when it cannot see any.
- **Finding 8.2 counts flows set to Anyone, restricted flows and flows with no recognized setting separately.**

  <details>
  <summary>Details</summary>

  Finding 8.2 (HTTP request triggers) now counts flows set to Anyone, flows with no recognized setting, and restricted flows separately, shows whether each flow is On, Off or Suspended, and is Pass when every HTTP-triggered flow is restricted. A missing setting is listed to verify, never assumed safe or open.

  </details>
- **Finding 6.1 no longer misstates when the admin center fires its recommendation, and is Not verified when role members cannot be read.**

  <details>
  <summary>Details</summary>

  Finding 6.1 no longer says the admin center recommendation fires above 10 System Administrators (Microsoft Learn: more than 20, managed environments, preview), and is Not verified when the role members cannot be read instead of a Pass with a count of 0.

  </details>
- **Finding 2.4 now says that an admin who is only PIM-eligible and has not activated the role is listed as a non-admin creator.**
- **The open channel patterns no longer match channel names that only contain the letters "line".**
- **`tools/Test-ReadmeCoverage.ps1` reads the bullet layout the README now uses (it found no IDs before) and runs on Windows PowerShell 5.1 (`$PSScriptRoot` is empty in parameter defaults there).**
- **Two Microsoft Learn link titles now match the page titles.**
- **Writing CSV files no longer prints the `NoTypeInformation` obsolete warning on PowerShell 7.**

  <details>
  <summary>Details</summary>

  Writing CSV files no longer prints `WARNING: Parameter 'NoTypeInformation' is obsolete` on PowerShell 7 (once for every file written). The switch is now passed only on Windows PowerShell 5.1, where it is still needed to keep the `#TYPE` line out of the file, so the CSV output is unchanged on both editions. `tools/Export-Checklist.ps1` has the same fix.

  </details>

## 2.1.0 - 2026-11-17

### Added

- **Dataverse environment security checks (finding 6.6): IP firewall, cookie binding, content security policy and session timeouts.**

  <details>
  <summary>Details</summary>

  **Dataverse environment security checks** (finding 6.6): IP firewall, IP address-based cookie binding, content security policy and session and inactivity timeouts. All are informational and recommended when not configured. Guest access to Dataverse (5.7) is a Warning on production and default environments.

  </details>
- **Copilot Studio agent access checks (9.1): multitenant agents and agents that do not ask for sign-in up front.**

  <details>
  <summary>Details</summary>

  **Copilot Studio agent access checks** (9.1): agents usable from other Microsoft Entra tenants (multitenant access policy) and agents that do not ask for sign-in up front. The second is a Warning only when the agent also uses maker credentials or SharePoint knowledge.

  </details>
- **Bot Transcript Viewer role holders** (6.5), including holders through group teams.
- **Managed Environment settings are read from the BAP `governanceConfiguration`: sharing limits, solution checker enforcement and maker welcome content.**

  <details>
  <summary>Details</summary>

  **Managed Environment settings** read from the BAP `governanceConfiguration`: sharing limits on the default environment for canvas apps (7.1) and agents (9.4), solution checker enforcement (7.6), and maker welcome content (1.3, only when the API returns it).

  </details>
- **New risk signals in the agent risk register (multitenant access, sign-in only when a topic asks) and the environment profile (guest access to Dataverse).**
- **Why line** under each recommended action, in "Fix these first" and in each finding card, plus the `Why` column in `findings.csv` and `findings.json`.
- **Microsoft Learn links** on every finding and in the exports.
- **About dialog and disclaimers in the report and the script header.**
- **README rewritten with parameters, access requirements, scoring, a full reference of every check with its recommendation, why and Microsoft Learn links, known gaps and troubleshooting.** `.PARAMETER` help for every parameter.
- **`CONTRIBUTING.md` and `tools/Test-ReadmeCoverage.ps1`.**

### Changed

- **Managed Environments coverage (3.4) is informational and recommended**, not a Fail or Critical finding. Rolling it out is each customer's decision.
- **Optional features chosen per customer (IP firewall, cookie binding, content security policy, session timeouts, sharing limits, solution checker enforcement) are reported as Pass or Info, never as gaps.**
- **Report restyled in a Microsoft blue theme; status colors were adjusted so they stay readable.**
- **`Add-Unavailable` accepts `-Severity` and `-AlsoCovers`.**

## 2.0.0

Initial release: the read-only review script and its HTML, CSV and JSON outputs, with the maturity band, "Fix these first", Start here, roadmap, scorecard, usage lens, agent risk register, environment profile, findings with evidence, manual checks, data collection health and baseline comparison.
