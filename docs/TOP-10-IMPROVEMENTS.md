<!-- top-10-improvements:tracker v1 -->
# Top 10 Improvements: PowerPlatformGOVerview

The highest-value, lowest-risk changes for this project, maintained with the `top-10-improvements` skill.

- **Last refreshed:** 2026-12-06
- **Reviewed at commit:** `d33007e`
- **Active findings:** 5 of 10
- **Completed to date:** 0
- **Keep-alive:** none
- **Shortfall:** The five requested improvements are implemented on the feature branch and remain In progress until merged to main. No unrelated improvements were added during implementation.

## How this list is maintained

- Active holds up to 10 findings with evidence, Impact 3-5, Risk Low, and an Effort size. At most four findings per category.
- Completed, obsolete, and dismissed findings move to the Archive. Refill free slots from verified candidates. Never replace In progress findings.
- IDs carry no priority and are never reused; Rank sets priority. Never propose dismissed findings again.
- Impact: 5 = outage, data loss, broken core flow, or likely-exploitable hole; 4 = significant win on a common path; 3 = solid, narrower win. Effort: S up to one hour, M up to one day, L more than one day.
- Refresh with the `top-10-improvements` skill and validate with its `scripts\validate_tracker.py` tool. Do not commit tracker changes without the user's request.

## Active findings

| Rank | ID | Category | Finding | Impact | Risk | Effort | Status |
|---:|---|---|---|---:|---|---|---|
| 1 | T10-003 | Reliability | Bound individual API request waits | 4 | Low | S | In progress |
| 2 | T10-001 | Reliability | Normalize structured flow triggers before grouping | 4 | Low | M | In progress |
| 3 | T10-002 | Reliability | Reject malformed paged response envelopes | 4 | Low | M | In progress |
| 4 | T10-005 | Usability | Preserve finding links when clipboard copying fails | 3 | Low | S | In progress |
| 5 | T10-004 | Reliability | Distinguish missing history evidence from empty tables | 3 | Low | M | In progress |

## Finding details

### T10-003 - Bound individual API request waits
- **Category:** Reliability
- **Impact:** 4
- **Risk:** Low
- **Effort:** S
- **Evidence:** `Invoke-PPCSReview.ps1:958` and `Invoke-PPCSReview.ps1:988`: the implemented timeout is validated and forwarded on every API request. Commit afdbf3e replaces the formerly unbounded request; existing retry and failure handling are preserved.
- **Why it matters:** One unresponsive service should not prevent the remaining checks and report from finishing, especially on Windows PowerShell 5.1.
- **Proposed change:** Implemented: public ApiTimeoutSec defaults to 300 seconds; internal TimeoutSec overrides individual calls. Timeout errors follow existing failure handling and no-retry submission rules. Merge the integrated branch after review.
- **Risk & rollback:** Only stalled requests exceeding the documented limit change behavior; normal responses, authorization, and retry rules remain unchanged. Allow a larger limit for legitimate long-running reads. Revert the request option to restore prior behavior.
- **Verify:** tools\Test-ApiFailures.ps1 passes 251 checks on both editions, including limits, overrides, timeouts, continuation and single submission. The integrated Office regression also checks that the configured timeout appears in JSON, HTML and Word output.
- **Added:** 2026-12-06
- **Work:** Implemented in 43a7086; integrated as afdbf3e on russrimm-project-improvements. Awaiting merge to main. Eight dependent test mocks were updated for the new HTTP argument.

### T10-001 - Normalize structured flow triggers before grouping
- **Category:** Reliability
- **Impact:** 4
- **Risk:** Low
- **Effort:** M
- **Evidence:** `Invoke-PPCSReview.ps1:2298`, `Invoke-PPCSReview.ps1:2400` and `Invoke-PPCSReview.ps1:2937`: Get-TriggerText now normalizes both grouping and usage evidence. Commit d7e0f74 fixes the reproduced non-IComparable exception without changing valid string labels.
- **Why it matters:** Structured flow triggers can abort the inventory step before finding 8.2 and Power Pages checks are emitted, and produce unhelpful usage evidence.
- **Proposed change:** Implemented one normalization helper and both dependent call sites. Merge the integrated branch after review.
- **Risk & rollback:** Only unsupported object shapes gain stable display labels; valid string triggers and tenant reads are unchanged. Revert the helper and its two call sites.
- **Verify:** tools\Test-FlowTrigger.ps1 passes 44 checks on both editions, covering string, object, mixed and missing triggers, finding 8.2, readable usage labels and subsequent Power Pages findings; summaries are compared independently of tie order.
- **Added:** 2026-12-06
- **Work:** Implemented in cf73b1c; integrated as d7e0f74 on russrimm-project-improvements. Awaiting merge to main.

### T10-002 - Reject malformed paged response envelopes
- **Category:** Reliability
- **Impact:** 4
- **Risk:** Low
- **Effort:** M
- **Evidence:** `Invoke-PPCSReview.ps1:996-1003` and `Invoke-PPCSReview.ps1:1029-1053`: paged JSON and collection shapes are now validated. Commit 70d9493 replaces success-shaped empty results from malformed envelopes with logged failures.
- **Why it matters:** Missing data must not appear to prove that an inventory is empty. This affects trust in catalog results and other paged checks.
- **Proposed change:** Implemented recognized collection validation, cross-edition root-array preservation and explicit failures for malformed later pages. Merge the integrated branch after review.
- **Risk & rollback:** Valid API collections keep their behavior. Only malformed answers stop looking successful; no public request contract or access control changes. Revert collection validation if compatibility issues arise.
- **Verify:** tools\Test-ApiPaging.ps1 passes 371 checks on both editions, including supported envelopes and root arrays, invalid collections, malformed later pages, pagination and Not verified catalog findings. The test fails against the original implementation.
- **Added:** 2026-12-06
- **Work:** Implemented in bfb7012; integrated as 70d9493 on russrimm-project-improvements. Awaiting merge to main.

### T10-005 - Preserve finding links when clipboard copying fails
- **Category:** Usability
- **Impact:** 3
- **Risk:** Low
- **Effort:** S
- **Evidence:** `Invoke-PPCSReview.ps1:7079-7083`: clipboard rejection and synchronous throws now navigate and announce copy unavailability after routing. Commit 751e9e0 replaces the empty rejection callback while retaining successful copy behavior and native anchors.
- **Why it matters:** When clipboard access is denied, clicking a finding's link neither copies it nor navigates to it, with no explanation.
- **Proposed change:** Implemented fragment navigation and live feedback on failure, preserving successful copies and native behavior when the API is absent. Merge the integrated branch after review.
- **Risk & rollback:** Successful copies are unchanged. The failure path restores the anchor's normal purpose without adding permissions or network access. Revert the rejection handler.
- **Verify:** tools\Test-FindingLinks.ps1 passes 75 assertions on both editions. Native Browser canvas verification covered success, denial, synchronous throw, missing API/method, same-fragment denial, readable feedback, routing and Back/Forward. Playwright and Chrome DevTools could not start because Chrome was missing.
- **Added:** 2026-12-06
- **Work:** Implemented in 8d619f8; integrated as 751e9e0 on russrimm-project-improvements. Awaiting merge to main.

### T10-004 - Distinguish missing history evidence from empty tables
- **Category:** Reliability
- **Impact:** 3
- **Risk:** Low
- **Effort:** M
- **Evidence:** `Invoke-PPCSReview.ps1:6339-6360` and `Invoke-PPCSReview.ps1:6368-6377`: history reads now carry availability and unavailable tables are omitted with a static limitation. Commit c6df621 prevents fabricated drift without changing the comparison algorithm.
- **Why it matters:** Incomplete historical run folders can manufacture added or removed configuration events instead of identifying a coverage gap.
- **Proposed change:** Implemented explicit read availability, omission of unavailable tables and tenant-safe limitations. Complete history and verified empty tables retain existing comparisons. Merge the integrated branch after review.
- **Risk & rollback:** Complete history and actual empty tables compare as before. Only unsupported claims from missing evidence disappear; no saved-history migration is needed. Revert read-status handling to restore prior behavior.
- **Verify:** tools\Test-HistoryEvidence.ps1 passes 97 checks on both editions, covering complete and empty tables, missing and locked files, absent references, containment, visible tenant-safe limitations and no fabricated Added or Removed events.
- **Added:** 2026-12-06
- **Work:** Implemented in 8679a7e; integrated as c6df621 on russrimm-project-improvements. Awaiting merge to main.

## Backlog

Qualifying candidates waiting for a slot (at most 10). Re-verify before promotion.

| ID | Category | Candidate | Impact | Risk | Effort | Evidence |
|---|---|---|---:|---|---|---|

## Needs a decision

High-impact observations that fail only the Risk gate (at most five).

| ID | Category | Observation | Impact | Why it is not Low | Evidence |
|---|---|---|---:|---|---|

## Archive

| ID | Category | Finding | Outcome | Date | Reference / reason |
|---|---|---|---|---|---|
