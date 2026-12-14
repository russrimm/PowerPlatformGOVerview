<!--
One purpose per pull request. CONTRIBUTING.md has the ground rules, and they are binding.
Never put tenant data, tokens, passwords, SAS URLs or customer names in this description, a screenshot or an attachment.
-->

## What changes, and why

<!-- What a user sees differently, in a sentence or two. Link the issue if there is one ("Fixes #123"). -->

## How it was tested

Run `.\tools\Invoke-AllChecks.ps1` (PowerShell 7) and paste its summary table, or name each `tools\Test-*.ps1` your change touches.

| Edition | Tests run | Result |
|---|---|---|
| PowerShell 7 | | |

<!-- The tests run on PowerShell 7 only (each has `#requires -Version 7.0`); only Test-PowerShell7Required.ps1 starts Windows PowerShell 5.1, to prove that the script refuses it. -->

- [ ] The tests above ran without a tenant, against made-up answers.
- [ ] For a change to a check: I also ran it against a tenant I own and attached its `api-log.csv`, made with `-Redact`. I read the file first, because it still names API paths and error text.
- [ ] I did not run it against a tenant, because:

## Checklist

- [ ] Read-only: nothing in a tenant is created, changed or deleted.
- [ ] Data that could not be read is Not verified, never Pass. Optional features are Pass or Info, not gaps.
- [ ] Every file the script writes goes through `-Redact`, and tenant text is encoded (HTML, CSV, Word, PowerPoint).
- [ ] US English. `Invoke-PPCSReview.ps1` stays UTF-8 with a byte order mark, CRLF and ASCII only.
- [ ] The documentation is in the same pull request: the README or a page under `docs\`; for a check, `docs\checks.md` and `docs\check-reference.csv`, then `.\tools\Export-CheckTable.ps1`.
- [ ] `CHANGELOG.md` has an entry (a headline sentence, then the full text under Details), and `$ScriptVersion` is bumped for a change a user can see.
