# Security policy

## Supported versions

This is a personal project, not an official Microsoft product. Security fixes go into the latest version on the `main` branch of this repository; older copies are not patched, so download the script again before you run it against a production tenant.

## Reporting a vulnerability

Please report a vulnerability privately, not in a public issue or pull request:

- Use **Report a vulnerability** on the repository's **Security** tab (GitHub private vulnerability reporting), or
- email Russ Rimmerman at [russ.rimmerman@microsoft.com](mailto:russ.rimmerman@microsoft.com).

Say what the problem is, which file and version it affects (the script version is at the top of `report.html` and in `run-summary.json`), how to reproduce it, and what an attacker gains. This is a personal project, so there is no service-level commitment, but reports are read and answered as soon as possible.

**Do not include real tenant data, tokens, passwords, SAS URLs or customer names** in a report, a screenshot or an attached `api-log.csv`. Use made-up data (the tests in `tools\Test-Security.ps1` show how), or run with `-Redact` and read the files before you attach them. If you found a real secret in this repository or its history, report only where it is and what kind it is; it should be rotated.

A problem in a Microsoft service that the script calls (Power Platform, Microsoft Graph, Dataverse, Microsoft Entra ID) is not a problem in this script. Report it to the Microsoft Security Response Center at <https://msrc.microsoft.com/create-report>.

## What counts

Examples of what is in scope: a name, description or other text from a tenant that runs script in a report, or becomes markup, a field, a macro or a live link in the Word report or the PowerPoint deck; a CSV cell that runs as a formula; a secret, token or password that reaches a file, the console or the API log; a request that sends an access token to a host the script is not set up to use; a way to make the script write outside its output folder, or to make a run stall; an instruction in the documentation that makes a user run unverified code.

[docs/security.md](docs/security.md) describes the threat model, what the script writes to disk, what `-Redact` does and does not remove, and the residual risks.
