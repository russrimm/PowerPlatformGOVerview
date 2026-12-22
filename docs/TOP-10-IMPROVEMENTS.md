<!-- top-10-improvements:tracker v1 -->
# Top 10 Improvements: PowerPlatformGOVerview

The highest-value, lowest-risk changes for this project, maintained with the `top-10-improvements` skill.

- **Last refreshed:** 2026-12-22
- **Reviewed at commit:** `c54088f`
- **Active findings:** 3 of 10
- **Completed to date:** 23
- **Keep-alive:** none
- **Shortfall:** Only three candidates qualified. The earlier ten Active findings and two decisions were re-verified; the code the key-number lists touch and the tests that failed were scanned; no whole-project scan was run. Rows citing files changed since were re-checked at c54088f.

## How this list is maintained

- Active holds up to 10 findings with evidence, Impact 3-5, Risk Low, and an Effort size. At most four findings per category.
- Completed, obsolete, and dismissed findings move to the Archive. Refill free slots from verified candidates. Never replace In progress findings.
- IDs carry no priority and are never reused; Rank sets priority. Never propose dismissed findings again.
- Impact: 5 = outage, data loss, broken core flow, or likely-exploitable hole; 4 = significant win on a common path; 3 = solid, narrower win. Effort: S up to one hour, M up to one day, L more than one day.
- Refresh with the `top-10-improvements` skill and validate with its `scripts\validate_tracker.py` tool. Do not commit tracker changes without the user's request.

## Active findings

| Rank | ID | Category | Finding | Impact | Risk | Effort | Status |
|---:|---|---|---|---:|---|---|---|
| 1 | T10-025 | Performance | Cache the split path in Get-Prop | 3 | Low | S | Open |
| 2 | T10-024 | Usability | Do not blame permissions in the Recommendation of a finding whose call answered HTTP 200 in the wrong shape | 3 | Low | S | Open |
| 3 | T10-026 | Testing | Give the slow reviews of Test-Portfolio a timeout that survives a busy machine | 3 | Low | S | Open |

## Finding details

### T10-025 - Cache the split path in Get-Prop
- **Category:** Performance
- **Impact:** 3
- **Risk:** Low
- **Effort:** S
- **Evidence:** `Invoke-PPCSReview.ps1:922-940`: Get-Prop replaces and splits its path on every call. In a scratch benchmark, 40,000 calls on made-up inventory rows took 1.1 to 1.6 s of CPU, against 0.45 to 0.53 s with the split cached; plain member access took 0.02 s.
- **Why it matters:** Every inventory loop calls Get-Prop several times for each app, flow and agent, so a tenant with 100,000 assets spends tens of seconds in path handling.
- **Proposed change:** Keep the return values and cache the split segments for each path in a script dictionary (the paths are literals in the code); leave the callers alone.
- **Risk & rollback:** One helper with the same results for dictionaries, objects, missing members, nulls and @odata keys; the cache holds only a few hundred literal paths. Revert the function.
- **Verify:** Add a case to tools\Test-OutputFastPaths.ps1 that compares the old and the new function on a corpus of those shapes; all existing tests still pass.
- **Added:** 2026-12-22

### T10-024 - Do not blame permissions in the Recommendation of a finding whose call answered HTTP 200 in the wrong shape
- **Category:** Usability
- **Impact:** 3
- **Risk:** Low
- **Effort:** S
- **Evidence:** `Invoke-PPCSReview.ps1:2161-2169`: Get-ApiFailureAdvice returns "Check permissions or endpoint availability" for every status except a refused Power Platform API call, so a finding such as 7.1 with a 200 answer in the wrong shape tells the user to check permissions.
- **Why it matters:** The advice sends the reader to fix permissions that are fine and hides that the service answered in a shape the script does not know, for example after a preview endpoint changed.
- **Proposed change:** Return advice for a 200 answer in the wrong shape that says so and suggests running again later or reporting it; keep the existing text for every other status.
- **Risk & rollback:** Recommendation text only; the finding stays Not verified and no call changes. Revert the new branch.
- **Verify:** Add a case to tools\Test-ApiFailures.ps1 that asks for the advice of a 200 answer in the wrong shape and of a 500 and checks both texts.
- **Added:** 2026-12-22

### T10-026 - Give the slow reviews of Test-Portfolio a timeout that survives a busy machine
- **Category:** Testing
- **Impact:** 3
- **Risk:** Low
- **Effort:** S
- **Evidence:** `tools\Test-Portfolio.ps1:1271-1285`: the stub reviews get a timeout of 0.1 minute (6 s), so a PowerShell child that takes longer to start is stopped before it writes its trace. On a busy machine 3 of 1,527 checks failed (Three reviews should have started, got 2); the test passed when run again.
- **Why it matters:** A busy local machine or CI runner reports a failed test that has nothing to do with the change, and the rerun costs a test of about five minutes.
- **Proposed change:** Raise the two timeouts to 0.4 minute (24 s), which still ends well before the 90 s sleep and inside the 80 s bound, or start the clock when the stub has written its trace.
- **Risk & rollback:** Test only, one file. Revert the numbers.
- **Verify:** Run the test with a busy loop on every logical processor, before and after: a missing trace fails it before and not after.
- **Added:** 2026-12-22

## Backlog

Qualifying candidates waiting for a slot (at most 10). Re-verify before promotion.

| ID | Category | Candidate | Impact | Risk | Effort | Evidence |
|---|---|---|---:|---|---|---|

## Needs a decision

High-impact observations that fail only the Risk gate (at most five).

| ID | Category | Observation | Impact | Why it is not Low | Evidence |
|---|---|---|---:|---|---|
| T10-016 | Performance | Per-environment Dataverse reads run one after another | 4 | Evaluated, not implemented: sixteen loops change shared script state (API log, token refresh, caches); PowerShell 7 has ForEach-Object -Parallel, but it needs pure collectors, an in-order merge and a shared limiter that honors Retry-After. Not provable safe. | `Invoke-PPCSReview.ps1:5479`: Get-DataverseTargets feeds sixteen sequential loops (found by tools\Test-StepProgress.ps1); no parallel call exists. Learn: 6,000 requests per user per 5 minutes and 52 concurrent calls (https://learn.microsoft.com/en-us/power-apps/developer/data-platform/api-limits) |

## Archive

| ID | Category | Finding | Outcome | Date | Reference / reason |
|---|---|---|---|---|---|
| T10-001 | Reliability | Normalize structured flow triggers before grouping | Done | 2026-12-07 | PR #40, cac4623 |
| T10-002 | Reliability | Reject malformed paged response envelopes | Done | 2026-12-07 | PR #42, 76b260e |
| T10-003 | Reliability | Bound individual API request waits | Done | 2026-12-07 | PR #39, 0138b93 |
| T10-004 | Reliability | Distinguish missing history evidence from empty tables | Done | 2026-12-07 | PR #41, b66e153 |
| T10-005 | Usability | Preserve finding links when clipboard copying fails | Done | 2026-12-07 | PR #38, ee2bf2a |
| T10-018 | Usability | Name an answer in the wrong shape correctly in Getting more coverage | Done | 2026-12-08 | 06d19c1 on russrimm-improvements-round-3 (PR #46) |
| T10-019 | Documentation | Write the owner title as Principal Microsoft Cloud Solution Architect in the README, CONTRIBUTING, blog post, script header and About card | Done | 2026-12-08 | dc04ea8 on russrimm-improvements-round-3 (PR #46) |
| T10-020 | Documentation | Remove the stale pull request wording from the security notes | Done | 2026-12-08 | 57dd50a on russrimm-improvements-round-3 (PR #46) |
| T10-021 | Documentation | List every test script in the README and CONTRIBUTING.md and check it | Done | 2026-12-08 | fb8f97a on russrimm-improvements-round-3 (PR #46) |
| T10-022 | Documentation | Give -AuthMethod its own help entry and check parameter documentation | Done | 2026-12-08 | 9f3be44 on russrimm-improvements-round-3 (PR #46) |
| T10-023 | Documentation | Say Start here is 14 checks plus two usage-first rows | Done | 2026-12-08 | beff94b on russrimm-improvements-round-3 (PR #46) |
| T10-006 | Reliability | Read response headers on Windows PowerShell 5.1 | Done | 2026-12-22 | 79b47ad, in main (PR #45); Test-ResponseHeaders passes |
| T10-007 | Performance | Speed up evidence CSV export and report tables | Done | 2026-12-22 | b051f0f, in main (PR #45); Test-OutputFastPaths passes |
| T10-008 | Usability | Group Not verified findings by cause with one action each | Done | 2026-12-22 | 280d152, in main (PR #45); Get-CoverageGap and Test-CoverageGaps exist |
| T10-009 | Usability | Add -FailOn and exit codes for pipelines | Done | 2026-12-22 | 7a00fad, in main (PR #45); Test-RunGate passes |
| T10-010 | Observability | Print progress for the long per-environment steps | Done | 2026-12-22 | aec3f4f, in main (PR #45); Test-StepProgress passes |
| T10-011 | Performance | Speed up Add-EvidenceOwner for large evidence tables | Done | 2026-12-22 | f173612, in main (PR #47); Resolve-EvidenceOwnerName and Test-OutputFastPaths exist |
| T10-012 | Observability | Stop counting the expected Advisor HTTP 400 as a failed call | Done | 2026-12-22 | f15d808, in main (PR #47); Test-AdvisorProgress passes |
| T10-013 | Documentation | Reconcile the documented check and checklist counts | Done | 2026-12-22 | 4288c34, in main (PR #47); Test-DocsConsistency passes |
| T10-014 | Testing | Run Invoke-Review end to end against a mock tenant in CI | Done | 2026-12-22 | c0890e8, in main (PR #47); Test-EndToEnd passes |
| T10-015 | Reliability | Add an opt-in checkpoint and resume path for long runs | Done | 2026-12-22 | 9be6273, in main (PR #47); -CheckpointPath and Test-Checkpoint exist |
| T10-017 | Reliability | Cover every environment by default (the Dataverse limit defaulted to 10) and say when a limit cuts a step | Done | 2026-12-22 | in main (PR #45); the four environment limits default to 0 |
| T10-027 | Testing | Pin the file time of the bad-date fixture in Test-Portfolio, which broke CI from 2026-12-22 12:00 UTC | Done | 2026-12-22 | e06cc13, in main (PR #58); Test-Portfolio passes on today's clock |
