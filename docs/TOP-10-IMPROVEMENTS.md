<!-- top-10-improvements:tracker v1 -->
# Top 10 Improvements: PowerPlatformGOVerview

The highest-value, lowest-risk changes for this project, maintained with the `top-10-improvements` skill.

- **Last refreshed:** 2026-12-08
- **Reviewed at commit:** `2c8ea23`
- **Active findings:** 5 of 10
- **Completed to date:** 5
- **Keep-alive:** none
- **Shortfall:** This round was limited to the five highest-impact improvements, which are implemented on the feature branch (PR #44) and stay In progress until merged to main. The remaining slots are not filled: the runners-up wait in the Backlog and two larger candidates wait in Needs a decision.

## How this list is maintained

- Active holds up to 10 findings with evidence, Impact 3-5, Risk Low, and an Effort size. At most four findings per category.
- Completed, obsolete, and dismissed findings move to the Archive. Refill free slots from verified candidates. Never replace In progress findings.
- IDs carry no priority and are never reused; Rank sets priority. Never propose dismissed findings again.
- Impact: 5 = outage, data loss, broken core flow, or likely-exploitable hole; 4 = significant win on a common path; 3 = solid, narrower win. Effort: S up to one hour, M up to one day, L more than one day.
- Refresh with the `top-10-improvements` skill and validate with its `scripts\validate_tracker.py` tool. Do not commit tracker changes without the user's request.

## Active findings

| Rank | ID | Category | Finding | Impact | Risk | Effort | Status |
|---:|---|---|---|---:|---|---|---|
| 1 | T10-006 | Reliability | Read response headers on Windows PowerShell 5.1 | 4 | Low | S | In progress |
| 2 | T10-007 | Performance | Speed up evidence CSV export and report tables | 4 | Low | M | In progress |
| 3 | T10-008 | Usability | Group Not verified findings by cause with one action each | 4 | Low | M | In progress |
| 4 | T10-009 | Usability | Add -FailOn and exit codes for pipelines | 3 | Low | M | In progress |
| 5 | T10-010 | Observability | Print progress for the long per-environment steps | 3 | Low | M | In progress |

## Finding details

### T10-006 - Read response headers on Windows PowerShell 5.1
- **Category:** Reliability
- **Impact:** 4
- **Risk:** Low
- **Effort:** S
- **Evidence:** `Invoke-PPCSReview.ps1:717-757`: the header helpers named System.Net.Http types, which Windows PowerShell 5.1 does not load. Measured against a real loopback 429: Retry-After 17 gave the 3 s default, the request ID was empty and the Location header of a 202 was empty.
- **Why it matters:** On 5.1 throttled calls retry too early and fail, api-log.csv has no request IDs, and the Copilot Credit usage report (18.6, 18.7 fallback) cannot find its operation address.
- **Proposed change:** Implemented: recognize header collections by their members instead of type names, and honor Retry-After given as an HTTP date. PowerShell 7 behavior is unchanged.
- **Risk & rollback:** Only a previously swallowed error disappears; PowerShell 7 reads the same values and the cap of two minutes is unchanged. Revert the two helper functions to restore the old behavior.
- **Verify:** tools\Test-ResponseHeaders.ps1 passes 22 checks on both editions; 13 of them fail on Windows PowerShell 5.1 against the original script.
- **Added:** 2026-12-07
- **Work:** Implemented in 79b47ad on russrimm-top-5-improvements-round-2. Awaiting pull request review and merge.

### T10-007 - Speed up evidence CSV export and report tables
- **Category:** Performance
- **Impact:** 4
- **Risk:** Low
- **Effort:** M
- **Evidence:** `Invoke-PPCSReview.ps1:854`, `Invoke-PPCSReview.ps1:7361` and `Invoke-PPCSReview.ps1:7426`: every cell went through four helper functions. Profile with 100 environments, 60 agents and 108 findings: evidence export took 8.8 s of the 24.2 s report write on PowerShell 7.
- **Why it matters:** Report writing for a large tenant dominated the end of the run, most of all on Windows PowerShell 5.1 (38.3 s for the same data).
- **Proposed change:** Implemented: plain text and number cells skip the helpers, tables decide column types once, and evidence files are written in one pass. Output is unchanged.
- **Risk & rollback:** Every evidence CSV, findings.csv and the HTML, JSON, Word and PowerPoint output of a made-up tenant were identical to the original apart from time stamps. Revert the three functions to restore the old code.
- **Verify:** tools\Test-OutputFastPaths.ps1 passes 69 checks on both editions and keeps the original code as a reference. Write time fell from 24.2 s to 17.5 s (PowerShell 7) and from 38.3 s to 21.2 s (Windows PowerShell 5.1).
- **Added:** 2026-12-07
- **Work:** Implemented in b051f0f on russrimm-top-5-improvements-round-2. Awaiting pull request review and merge.

### T10-008 - Group Not verified findings by cause with one action each
- **Category:** Usability
- **Impact:** 4
- **Risk:** Low
- **Effort:** M
- **Evidence:** `Invoke-PPCSReview.ps1:6126` and `Invoke-PPCSReview.ps1:6172`: Get-ApiHealth grouped failed calls by host and status but never tied them to findings, so a first run with missing permissions left the customer reading every Not verified finding. A demo run with refused permissions had 12 such findings in 4 causes.
- **Why it matters:** First-run permission friction (3.8, 2.5, Graph, 18.6) is the most common reason a review is incomplete; one list of causes and actions shortens the fix.
- **Proposed change:** Implemented: Get-CoverageGap groups them by service and cause with one action, shown in the console, the HTML and Word appendix and run-summary.json (CoverageGaps). No new call or permission.
- **Risk & rollback:** Adds output only; findings, scores and calls are unchanged and text from responses never reaches the summary. Revert the model function and its four output points.
- **Verify:** tools\Test-CoverageGaps.ps1 passes 58 checks on both editions; a demo run with refused permissions printed the four groups and the appendix table rendered in Edge with no console errors and the CSP intact.
- **Added:** 2026-12-07
- **Work:** Implemented in 280d152 on russrimm-top-5-improvements-round-2. Awaiting pull request review and merge.

### T10-009 - Add -FailOn and exit codes for pipelines
- **Category:** Usability
- **Impact:** 3
- **Risk:** Low
- **Effort:** M
- **Evidence:** `Invoke-PPCSReview.ps1:407`, `Invoke-PPCSReview.ps1:6240` and `Invoke-PPCSReview.ps1:13085`: the script ended with exit code 0 whatever it found and no exit code was documented, so a pipeline step could not tell a clean tenant from one with Critical gaps.
- **Why it matters:** Scheduled and pipeline runs need a result they can act on, and a run that verified almost nothing must not read as clean.
- **Proposed change:** Implemented: -FailOn None|Critical|High|Medium|Low (default None changes nothing) exits 2 for an open gap at the level, 3 when the tenant could not be rated, 0 otherwise; Gate block in run-summary.json.
- **Risk & rollback:** The default leaves the exit code as it was. Every file is written before the script exits and the sign-in is unchanged. Revert the parameter and the gate functions.
- **Verify:** tools\Test-RunGate.ps1 passes 46 checks on both editions, including the real exit code of a separate process; a demo run with -FailOn High printed the Gate line and exited 2.
- **Added:** 2026-12-07
- **Work:** Implemented in 7a00fad on russrimm-top-5-improvements-round-2. Awaiting pull request review and merge.

### T10-010 - Print progress for the long per-environment steps
- **Category:** Observability
- **Impact:** 3
- **Risk:** Low
- **Effort:** M
- **Evidence:** `Invoke-PPCSReview.ps1:807-821`: 16 loops (eleven Dataverse steps, environment settings, Managed Environment settings, credit controls, flow runs and app sharing) read one environment or resource at a time and printed nothing between Checking lines; only Advisor, throttling and the report steps had progress.
- **Why it matters:** In a large tenant these steps run for minutes and look hung, which invites an interrupted run and lost results.
- **Proposed change:** Implemented: a progress line every 15 seconds and nothing for a fast step, plus a line per inventory page, with counts and time only.
- **Risk & rollback:** Console output only; findings, files and calls are unchanged and no name, address or token is printed. Revert the two helpers and their call sites.
- **Verify:** tools\Test-StepProgress.ps1 passes 146 checks on both editions and finds every per-environment loop in the syntax tree; a slowed demo run printed lines such as Dataverse (per environment): 5 of 10 environment(s) done, 17 s elapsed.
- **Added:** 2026-12-07
- **Work:** Implemented in aec3f4f on russrimm-top-5-improvements-round-2. Awaiting pull request review and merge.

## Backlog

Qualifying candidates waiting for a slot (at most 10). Re-verify before promotion.

| ID | Category | Candidate | Impact | Risk | Effort | Evidence |
|---|---|---|---:|---|---|---|
| T10-011 | Performance | Speed up Add-EvidenceOwner for large evidence tables | 3 | Low | S | `Invoke-PPCSReview.ps1:5743`: per-row helper calls took about 2.4 s of the 17.5 s report write for 2,700 evidence rows in the benchmark |
| T10-012 | Observability | Stop counting the expected Advisor HTTP 400 as a failed call in Data collection health | 3 | Low | S | `Invoke-PPCSReview.ps1:6132` counts every call with Ok false, and `Invoke-PPCSReview.ps1:1496` shows the tenant-level 400 is expected |
| T10-013 | Documentation | Reconcile the automated check count in the CHANGELOG with the check table | 3 | Low | S | `CHANGELOG.md:32` says 177 automated checks; `tools\Export-CheckTable.ps1 -Check` reports 178 (the framework document and deck count of highest-value checks was not verified here) |
| T10-014 | Testing | Run Invoke-Review end to end against a mock tenant in CI | 3 | Low | M | `.github/workflows/validate.yml:20` lists parse, lint and unit-style tests only; no step runs the whole review, so a wiring change between steps is untested |

## Needs a decision

High-impact observations that fail only the Risk gate (at most five).

| ID | Category | Observation | Impact | Why it is not Low | Evidence |
|---|---|---|---:|---|---|
| T10-015 | Reliability | An interrupted long run loses every finding because results are kept in memory until the report is written | 4 | Needs a persisted checkpoint format and a resume path, a multi-step rollout | `Invoke-PPCSReview.ps1:12917`: Invoke-Review keeps findings in script memory until Write-Report |
| T10-016 | Performance | Per-environment Dataverse reads run one after another | 4 | Parallel reads change concurrency and throttling behavior on both PowerShell editions | `Invoke-PPCSReview.ps1:2593`: sixteen sequential loops, found by tools\Test-StepProgress.ps1 |
| T10-017 | Reliability | Some checks covered only the first 10 environments (the Dataverse limit defaulted to 10, and the notice was one line among the limitations) | 4 | Implemented on russrimm-cover-all-environments (stacked on PR #44): the default becomes all environments, so a large tenant runs longer (about 34 calls each), and it touches more than 3 files; the owner decides whether to keep that default | `Invoke-PPCSReview.ps1:396` and `Invoke-PPCSReview.ps1:3496`: the four environment limits default to 0 (all) and Get-DataverseTargets records coverage; before, the default was 10 (line 390 at the base commit) |

## Archive

| ID | Category | Finding | Outcome | Date | Reference / reason |
|---|---|---|---|---|---|
| T10-001 | Reliability | Normalize structured flow triggers before grouping | Done | 2026-12-07 | PR #40, cac4623 |
| T10-002 | Reliability | Reject malformed paged response envelopes | Done | 2026-12-07 | PR #42, 76b260e |
| T10-003 | Reliability | Bound individual API request waits | Done | 2026-12-07 | PR #39, 0138b93 |
| T10-004 | Reliability | Distinguish missing history evidence from empty tables | Done | 2026-12-07 | PR #41, b66e153 |
| T10-005 | Usability | Preserve finding links when clipboard copying fails | Done | 2026-12-07 | PR #38, ee2bf2a |
