# Security model

This page describes how `Invoke-PPCSReview.ps1` handles sign-in, tenant data and the files it writes, what was reviewed, and what risk is left. It is a description of a review, not a guarantee: a review cannot prove that no risk remains. To report a problem, see [SECURITY.md](../SECURITY.md).

## What the script is

A read-only PowerShell script that a Power Platform or Microsoft 365 administrator runs on their own machine against their own tenant. It signs the administrator in, reads configuration through Microsoft APIs, evaluates checks and writes a report folder. It does not run a service, accept connections, change anything in the tenant or send data anywhere except the Microsoft endpoints it reads from.

## Threat model

| Input | Who controls it | What could go wrong |
|---|---|---|
| Names, descriptions, owners and URLs of apps, flows, agents, environments, connectors, connections, topics and knowledge sources | **Any maker in the tenant.** Treat it as hostile. | Script in the report (`<script>`, event handler attributes, `javascript:` links); spreadsheet formulas in CSV files; credentials in a URL copied into the report; text that stalls a scan; a destination host named to look like a Microsoft host |
| API responses (including next links and Dataverse URLs) | Microsoft services; untrusted for anything the script does with them | A response that steers the access token to another host |
| Files in the history folder, the baseline folder, the exceptions file and the checklist CSV | The person who runs the script (and anyone who can write to those folders) | Forged trends; hostile text in a file the script reads |
| The report and CSV files | Read by administrators and shared with others | Anything above, plus personal data and tenant details leaving the machine |

Out of scope: a compromised machine or administrator account, a compromised Microsoft service, and what other people do with a report you share.

## Sign-in and tokens

- **Device code** (default): the script asks `login.microsoftonline.com` for a device code, the administrator signs in in a browser, and the script keeps the access and refresh tokens **in memory only**. The default client is the public Azure PowerShell client; you can use your own public-client app registration with `-ClientId`. The script never asks for a password or a client secret and has none.
- **`-AuthMethod Az`** uses the `Az.Accounts` session. **`-AuthMethod Token`** uses a token you supply; prefer the `PPCS_ACCESS_TOKEN` environment variable to `-AccessToken`, because a command-line argument is visible in shell history and process listings (the script warns when you pass it).
- **Least privilege.** The sign-in is delegated, so the script can read only what the signed-in person can read. Use a read-only role such as Power Platform Administrator for the Power Platform checks and Global Reader for the Microsoft Entra checks (see [Access required](../README.md#access-required)). The script asks for `<resource>/.default`, so the effective scopes are whatever your app registration or the default client has consent for. The script itself only reads. The only POST requests are reads that the service requires as a POST: the inventory query and, when the older credit consumption call is refused and `-SkipCreditReport` is not used, one request for the Copilot Credit usage report (the service builds it in the background; the script follows only the operation and file addresses that are `https` on the Power Platform API host, under the report's own path, and never retries the submission).
- **Where a token can go.** `Invoke-Api` is the only function that attaches an access token. It checks the address before every request (`Test-TokenHost`): it must be `https`, must not carry a user name, and must be the Power Platform API, BAP or Graph host this run was started with, or a Dataverse host (`dynamics.com`, `dynamics.cn`, `microsoftdynamics.us`, `microsoftdynamics.de`, `appsplatform.us`, `eaglex.ic.gov`, `microsoft.scloud`; the Dataverse URL of an environment comes from an API response). Otherwise it refuses, asks for no token and logs the refusal in `api-log.csv`. A next link (`@odata.nextLink`) is followed only when it is `https` on the same host and port as the request that returned it; otherwise paging stops, the result is marked incomplete and a Security limitation is recorded. The `Authorization` header is not forwarded on a redirect to another host: this was verified for this review on PowerShell 7.7 and Windows PowerShell 5.1 with a local test server, and it is not part of the CI tests.
- **What is never written.** Tokens, refresh tokens and `Authorization` headers are not written to a file, the API log or the console. `api-log.csv` records the endpoint without its query string, the status, timings, a request ID and the error the service returned as one line of up to 400 characters (its error code and message; control characters are removed and anything that looks like a bearer value, a JWT, a signed address or a query string is replaced, `Protect-ErrorText`).
- The optional `Az.Accounts`, Power Apps admin, MSCommerce and MicrosoftTeams modules keep their own sign-in caches, which this script does not control.

## What the script writes

Everything goes into one folder: `-OutputPath`, or `PPCS-Review-<timestamp>` in the current directory. **The folder is created with the permissions it inherits, and the script does not change them.**

| Files | What they hold | Sensitive because |
|---|---|---|
| `report.html`, `executive-overview.html`, `drift-report.html` | Findings, evidence tables, limitations, the signed-in user and the tenant ID | Names of users, environments, agents, apps and flows; hosts that agents and flows call |
| `report.docx`, `report.pptx` | The same results as a Word report and a PowerPoint deck (the deck has speaker notes), with the signed-in user as the author in the document properties | Same as above |
| `findings.csv`, `findings.json`, `findings-register.csv`, `evidence\*.csv`, `usage-*.csv`, `agent-risk-register.csv`, `environment-profile.csv`, `checklist-coverage.csv`, `accepted-risks.csv`, `drift-*.csv`, `run-summary.json` | The same data in machine-readable form | Same as above, plus owner display names and account IDs |
| `owner-outreach.csv`, `workitems-azure-devops.csv`, `workitems-jira.csv` | Hand-off files | User principal names of owners |
| `api-log.csv` | Every API call: endpoint path (no query string), status, request ID, error text | Environment and resource IDs in paths; error text from the service |
| The redaction map (only with `-RedactionMapPath`, written **outside** the output folder) | Each pseudonym with the real value | It is the key to un-redact; keep it private |
| A checkpoint folder (only with `-CheckpointPath`, **outside** the output folder, deleted when the run finishes) | The inventory, findings with their evidence, the API log and the other results gathered so far, as JSON (`ppcs-checkpoint.json` and the parts it names) | The real names, accounts and IDs of the tenant, **even with `-Redact`** (redaction happens when the files are written); never a token, a response header or the sign-in |

Treat the folder as confidential. Store it in a protected location (not a shared or synced folder that others can read), do not commit it (`.gitignore` excludes `PPCS-Review-*/`, `redaction-map*.csv`, `ppcs-checkpoint*/` and exception files), and delete it when you no longer need it. The script reads earlier run folders (`-HistoryPath`, `-BaselinePath`) and never changes them.

The console shows the signed-in user and tenant ID (`Signed in as ...`) and progress text. **Console output and PowerShell transcripts are not redacted.**

## Hardening of the output

- **HTML.** Every tenant string is encoded with `Format-Html` (`WebUtility.HtmlEncode`, which also encodes quotes) before it is written into the report, including attribute values. Tenant text is never written into a script, an `href` or `src`, a class name or a selector. The only links are in-page anchors, the `evidence\` CSV files, Microsoft Learn pages and two links to the author's profile and a third-party governance tool, all opened with `rel="noopener noreferrer"`. The page loads nothing from the network.
- **Word and PowerPoint.** `report.docx` and `report.pptx` are Office Open XML written by the script itself (no Office, COM, module or download). Every tenant string passes through `Get-OfficePlain`, which redacts first (with `-Redact`), turns control characters and line breaks into spaces, removes bidirectional controls and characters that XML 1.0 forbids (lone surrogates; a valid emoji is kept) and cuts long text with an ellipsis, and then through `ConvertTo-XmlEscaped`, so a name such as `</w:t></w:r>...` or `<script>` stays text. A hyperlink is created only for an `https` address on `learn.microsoft.com` (or the related tool named in the report) with no user name and the default port (`Test-OfficeLinkUrl`); an address from the tenant, `javascript:`, `file:` and `data:` never become links, and there is no other external relationship. The files hold no macros, embedded objects, images, external templates or fields other than a plain `TOC` field and `PAGE`/`NUMPAGES`, and ask Word for no field update, so opening them does not prompt or fetch anything. Every XML part is parsed (DTDs prohibited) before the file is written, the file is written to a temporary name and moved into place, and the ZIP uses forward-slash names, UTF-8 without a byte order mark and a fixed time stamp. `tools\Test-OfficeReports.ps1` checks all of this with hostile text, and the files were opened in Microsoft Word and PowerPoint.
- **Script.** The report script has no `innerHTML`, `document.write` or `eval`. The address hash is decoded and used only to look up an element by ID (`getElementById`), never to build a selector or markup. Search and sorting read `textContent`.
- **Content-Security-Policy.** Every HTML file carries a `<meta http-equiv="Content-Security-Policy">` that allows the two inline scripts by hash and blocks every other script, request, frame, image (except `data:`), font, object, form and `<base>`: `default-src 'none'; script-src 'sha256-...'; style-src 'unsafe-inline'; img-src data:; base-uri 'none'; form-action 'none'`. Inline styles are still allowed because the report uses them. The policy is a second line of defense; encoding is the first. It is added after redaction, so redaction cannot alter it.
- **Checkpoints are untrusted input.** `-ResumeFrom` reads a folder the script wrote earlier, but it treats it as if someone else could have edited it. The manifest is limited to 1 MB and every part to 256 MB; file names in the manifest must match a fixed pattern (so no path can be named); the JSON is read with a depth limit, and every value is rebuilt from a fixed set of tags (text, numbers, dates, GUIDs, URIs, lists, hashtables, ordered dictionaries and custom objects) with a limit on nesting, on the number of values and on the length of a text; no type is created from a name in the file, nothing is run (a text that looks like a command stays text), and the findings and each result are checked for their shape before the run's own results are replaced. A checkpoint is used only by the same script version, PowerShell edition, redaction setting, scope parameters and tenant, and the checkpoint folder is refused when it is inside the output folder. Files are written to a temporary name and moved into place, and the manifest last. `tools\Test-Checkpoint.ps1` tests the refusals with crafted files.
- **CSV.** Every CSV goes through `Export-SafeCsv`. A text cell that starts with `=`, `+`, `-`, `@`, a tab or a carriage return is written with a leading apostrophe, so a spreadsheet shows it as text instead of running it as a formula. **The apostrophe is part of the cell in the file**: a script that reads these CSV files and needs the original text should strip a leading apostrophe. Numbers and dates are not changed.
- **File names** are `<finding key>-<check ID>-<slug>.csv`, where the slug holds only letters, digits and dashes and is at most 50 characters, so tenant text cannot form a path.
- **Credentials in URLs.** Where evidence names a destination (agent HTTP request nodes, knowledge sources, flow actions, service endpoints), only the host and port are recorded. The user name, password, query string and fragment are dropped, and the secret scans report that a secret exists, never its value. Hosts are classified (Microsoft or not, schema host or not) on whole domain labels, so `azure-exfil.example.net` counts as an outside host.
- **Bounded work.** The patterns that scan maker-written topic YAML do not backtrack across blank lines (they took minutes on 10,000 blank lines before). Paging stops after a page cap, retries are limited to four with a wait of at most two minutes, evidence rows are capped (`-EvidenceRowLimit`), and Dataverse scans are capped (`-MaxDataverseEnvironments`, `-MaxAgentComponentsPerEnvironment`, `-MaxFlowDefinitionsPerEnvironment`).

## Redaction (`-Redact`)

`-Redact` replaces names, accounts, GUIDs, URLs and hosts that the script collected with consistent pseudonyms in every file it writes (the Word and PowerPoint files and their document properties included), and then scans the output folder for anything it registered (and for emails, GUIDs and tenant hosts) and warns if a value survived. The scan reads inside `report.docx` and `report.pptx` too (the text of every XML part and every attribute, such as alt text and captions). It is **best effort**:

- A name that is an ordinary word (for example `Production` or `Test`), or a word the report's own text uses, is not replaced.
- Free text that names something the script did not collect (for example text a person typed into an exceptions reason, or a topic name inside an error message) can survive. Read the files before you share them.
- The console output, the PowerShell transcript and the redaction map are not redacted (the map holds the real values on purpose).
- Evidence columns that hold names need to be registered in `$script:RedactionColumns`; a new column that is not registered is not replaced until it is.

See [Sharing a report safely](../README.md#sharing-a-report-safely) for the full description.

## Supply chain and CI

- `.github/workflows/validate.yml` runs with `permissions: contents: read`, on `push` to `main` and on `pull_request` (not `pull_request_target`), uses no secrets, does not put `github.event.*` values into a `run:` step, pins `actions/checkout` to a commit and does not persist credentials. PSScriptAnalyzer is installed at a fixed version. Dependabot proposes updates to the pinned action.
- The tests in `tools\` use made-up data and temporary folders and make no network calls. `Export-CheckTable.ps1 -CheckLinks` (not run in CI) sends GET requests, without redirects or credentials, to the Microsoft Learn links in this repository.
- **Distribution.** The script is not code-signed and no hash is published, and it runs with a signed-in administrator's permissions. Read the script (it is plain text) or pin a commit you reviewed before you run it in a production tenant, download it from this repository only, and run `Unblock-File` only after you have looked at it. No instruction in this repository tells you to run code from a URL.

## What was reviewed

Review of version 2.2.0, by reading the code and running tests with made-up hostile data. It covered: sign-in and token handling; every `Invoke-WebRequest` and `Invoke-RestMethod` call and the hosts they reach; HTML, JavaScript and CSV output for injection from tenant text; query, command and path construction; file names and the output folder; redaction coverage; regular expressions applied to tenant text; the GitHub Actions workflow, tests and helper scripts; documentation instructions; the working tree and all 77 revisions of the Git history that existed then for secrets, tokens and personal data (none found); and the `.docx` and `.pptx` files (no macros, external links or personal metadata). The hostile-data tests run in CI (`tools\Test-Security.ps1`), and the generated pages were also loaded in Microsoft Edge to confirm that no script runs, that the Content-Security-Policy does not block the report's own script, and that paging, search, sorting and the Owner column still work. Changes made after 2.2.0 (see the CHANGELOG under Unreleased) are covered by the tests in CI, not by that review.

## Residual risks and what is not verified

- **Live tenants.** The checks were exercised against mocked answers. The new address rules (same-host next links, the Dataverse host list) were not run against a live tenant. If a Microsoft API returns a next link on another host, the run records a Security limitation and the result is incomplete rather than following it; a Dataverse URL on a domain that is not in the list is refused (shown as an API call that failed in `api-log.csv`). Tell the maintainer if that happens in your cloud.
- **The output folder is not encrypted or access-controlled by the script.** Anyone who can read it can read the tenant details in it.
- **Redaction is best effort** (see above), and console output is not redacted.
- **A hostile name can still be misleading.** Encoding stops it from running, but a maker can name an agent to look like something else, and a report is only as accurate as the data the APIs return.
- **Knowledge-source URLs are recorded without their query string and user name, but their path is kept.** A SharePoint sharing link keeps the part of its path that identifies the share, so treat the evidence as confidential.
- **History and baseline folders are trusted for numbers.** Text from them is encoded like any other, but someone who can write to the folder that holds earlier runs can forge the trend charts.
- **Server-controlled waits.** A service that always answers `429` with a long `Retry-After` can slow a run (four retries per call, at most two minutes each).
- **Outside-host check 8.6 is a heuristic.** Hosts are matched on whole domain labels against a list of Microsoft domains (commercial, US government and China clouds). Domains that Microsoft owns but anyone can host on, such as `azurewebsites.net`, `azure-api.net` and `azurefd.net`, still count as Microsoft, so a destination hosted there is not listed as outside. A Microsoft domain missing from the list is listed as outside, which is the safe direction.
- **Supply chain.** The script is distributed as plain text from a Git repository without a signature. The one shared dependency is the public Azure PowerShell client ID used by default for device-code sign-in.
- **Git history.** The sample report in `docs/sample-report` came from a real tenant and was redacted by hand. An earlier commit (`b8a15ed`) contains one agent name that resembles a customer name; it was removed from the current file, and the history was not rewritten.

## Tests

Run these from PowerShell 7 (`pwsh`); the tests do not start in Windows PowerShell 5.1, which the script itself still supports (see CONTRIBUTING.md, "Tests run on PowerShell 7").

```powershell
.\tools\Test-Security.ps1          # hostile text, CSV formulas, token hosts, credentials in URLs, regex run time, CSP hashes
.\tools\Test-Security.ps1 -KeepReportPath C:\Temp\hostile   # also keep the generated pages so you can open them in a browser
.\tools\Test-OfficeReports.ps1     # the Word report and the deck: hostile text, links, fields, relationships, -Redact (also scans inside the files)
```
