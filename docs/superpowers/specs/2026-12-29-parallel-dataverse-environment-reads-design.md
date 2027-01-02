# Parallel Dataverse environment reads: design

Status: proposed for T10-016 ("Per-environment Dataverse reads run one after another").
Related: issue #62, draft PR #63, tracker `docs/TOP-10-IMPROVEMENTS.md` row T10-016.

## Problem

Eleven Dataverse checks loop over every targeted environment one after another.
Each environment takes about 34 calls, and `Get-DataverseTargets` can return
every environment in the tenant, so a large tenant makes thousands of calls
serially (about 13 to 25 minutes for 84 environments at 0.25 to 0.5 seconds per
call).

The loops cannot simply become `ForEach-Object -Parallel`: each loop body
mutates shared script state (`$script:ApiLog`, `$script:Limitations`,
`$script:EnvFacts`, `$script:AccessRows`, `$script:AccessEnvRead`,
`$script:AgentAccess`, `$script:DvTeams`, `$script:DvTeamMembers`,
`$script:DvMemberFailures`, `$script:Kpi`) and calls `Get-AccessTokenFor`, whose
Device Code path rotates a refresh token. Uncontrolled concurrency would also
break Dataverse API limits.

## Goals

1. Add `-DataverseParallelism <n>` (1 to 52, default 1). At 1, behavior is
   identical to today: the same calls, in the same order, with the same console
   text and the same output files.
2. Above 1, read up to n environments at once inside each of the eleven
   Dataverse steps. The steps themselves stay sequential on the main thread.
3. Findings, `findings.csv`, `api-log.csv`, `run-summary.json`, access rows and
   environment facts are identical for 1 and for any value above 1.
4. Stay inside Dataverse limits: at most 52 concurrent calls, at most 6,000
   requests per user per 5 minutes, and any `Retry-After` pauses every worker.
5. Never refresh a token or rotate a Device Code refresh token in more than one
   thread.

## Non-goals

- Parallelising the steps themselves, the inventory, Copilot credit controls,
  environment settings, Managed Environment settings, flow runs or app sharing.
- Changing `-MaxDataverseEnvironments` or any cap, finding, check ID or report
  layout.
- Adding `DataverseParallelism` to the checkpoint fingerprint, run-summary
  parameters or report parameter tables.
- New external modules.

## Constraints

- PowerShell 7 only at runtime, but the whole script must stay parsable by
  Windows PowerShell 5.1: no ternary, `??`, `?.` or pipeline chains.
- Runspace APIs are .NET 8 / PowerShell 7 APIs.
- `tools\Test-StepProgress.ps1` AST rules stay green: every
  `foreach ($e in $targets)` loop still starts with `Step-LoopProgress
  $progress`, has a `$progress = Get-LoopProgress` assignment in the same
  function, and the number of `Step-LoopProgress` calls equals the number of
  such loops. No new loop over `$targets` may use that shape unless it starts
  with `Step-LoopProgress $progress`.
- `tools\Test-Checkpoint.ps1`: every `$script:` variable written inside a
  function must be in `CheckpointState`, `CheckpointAppend` or the
  `$notResults` list.
- `tools\Test-DocsConsistency.ps1` rule 8: a new parameter needs `.PARAMETER`
  help and a README parameter-table row.
- Every `tools\Test-*.ps1` is run by a `shell: pwsh` step in
  `.github\workflows\validate.yml`.

## Design

### Setting

Add `[ValidateRange(1, 52)][int]$DataverseParallelism = 1` beside
`$MaxDataverseEnvironments`. Mirror it to `$script:DvParallelism` during
top-level initialization. Default 1 keeps every existing console line and test
unchanged.

### Per-environment collectors

Each of the eleven step functions keeps its
`foreach ($e in $targets) { Step-LoopProgress $progress; ... }` loop, and keeps
its after-loop aggregation, findings, `Add-AccessSource` and `Add-Limitation`
calls. The part of the loop body that reads one environment moves into a
collector `Get-Dv<Name>Read` with `param($Env, [hashtable]$Context)`.

A collector performs the same reads and helper calls as the old body
(`Invoke-Api`, `Add-EnvFact`, `Add-AccessRow`, `Add-AccessEnvironment`,
`Add-DataverseTeamMemberCount`, `Add-DataverseGuestTeam`,
`Get-DataverseTeamSnapshot`, `Add-Limitation`) and returns a payload object
holding the rows and flags the main loop aggregates. Collectors do not add
findings, set `$script:Kpi`, call `Add-AccessSource`, or write
`$script:DeepAgentRows`.

| Step | Collector | Payload |
| --- | --- | --- |
| `Test-Dataverse` | `Get-DvOrganizationRead` | `Audit`, `Admins`, `Transcripts`, `Solutions` arrays; `Blocked`, `AdminRead`, `TeamPartial`, `ViaTeam` |
| `Test-DataverseEnvironmentSecurity` | `Get-DvEnvironmentSecurityRead` | `Row`, `Read` (group names read), `Skipped` |
| `Test-DataverseAccess` | `Get-DvAccessRead` | `Makers`, `Guests`, `AppAdmins`, `Viewers` arrays; `Ok`, `ViewersRead`, `ViewersNoTeams`, `MakerTeamPartial`, `GuestCut` |
| `Test-DataverseTeam` | `Get-DvTeamRead` | `EnvRows`, `TeamRows`, `PrivRows`; the per-environment counters and flags the loop increments |
| `Test-DataverseStructure` | `Get-DvStructureRead` | `BuRows`, `CsRows`, `Columns`, `Tables`; the per-environment flags and counters |
| `Test-DataverseAuthorRole` | `Get-DvAuthorRoleRead` | `Rows`, `Read`, `Highest` (role label to highest user count) |
| `Test-DataverseApplicationUser` | `Get-DvApplicationUserRead` | `Rows`, `Read`, `Cut`, `NoRoles` |
| `Test-DataverseIntegration` | `Get-DvIntegrationRead` | `Endpoints`, `Variables`, `Publishers`; `EndpointsRead`, `VariablesRead`, `VariablesTotal`, `VariablesSecret`, `PublishersRead` |
| `Test-DeepAgents` | `Get-DvAgentRead` | `Rows`, `SecretRows`; `Failed`, `Scanned` |
| `Test-DeepFlows` | `Get-DvFlowRead` | `HttpTriggers`, `Secrets`, `External`, `Suspicious`, `SecretActions`, `PlainHttp`; `SecretUnread`, `Total`, `Failed`, `Scanned` |
| `Test-AgentAccessControl` | `Get-DvAgentAccessRead` | `Rows`; `Failed`, `Read` |

### Batch orchestration

`Start-DvBatch -Targets $targets -Collector 'Get-Dv<Name>Read' -Context @{ AgentView = $AgentView }`
returns a batch; `Receive-DvResult $batch $e` returns one environment's payload;
`Stop-DvBatch $batch` cleans up and is safe to call twice. Each step wraps its
loop in `try { ... } finally { Stop-DvBatch $batch }`.

Sequential mode (`$script:DvParallelism -le 1`): `Start-DvBatch` returns an
inline batch and `Receive-DvResult` calls the collector in the main runspace for
that environment at that moment. No runspace, limiter, token snapshot or merge
is used, so existing global mocks and outputs are untouched.

Parallel mode: `Start-DvBatch` takes a token snapshot on the main thread (one
`Get-AccessTokenFor` per distinct target host, resource `https://<host>`),
creates one shared limiter, snapshots `$script:EnvFacts`, `$script:DvTeams`,
`$script:DvTeamMembers`, `$script:DvMemberFailures`, `$script:DeepAgentRows`
and the `AgentView` from `$Context`, creates a runspace pool of
`min($script:DvParallelism, target count)` runspaces, and starts one worker per
runspace pulling environments from a shared `ConcurrentQueue`. `Receive-DvResult`
waits for that environment's result, merges it into main state in target order,
and returns the payload. Progress lines count environments as received, in
scan order, identical to sequential.

### Worker isolation

Each worker runspace is new and dot-sources `Invoke-PPCSReview.ps1` with
`PPCS_DOTSOURCE=1` (the script's own `$scriptDir\Invoke-PPCSReview.ps1` path is
passed in), then dot-sources `$script:DvWorkerPrelude` when set (a test hook
only). The worker then:

- sets `$script:Ui.Quiet = $true` and `$script:GetPropPaths = @{}`;
- sets `$script:DvLimiter` to the shared limiter;
- seeds its own `$script:EnvFacts`, `$script:DvTeams`, `$script:DvTeamMembers`,
  `$script:DvMemberFailures`, `$script:AgentView` and `$script:DeepAgentRows`
  from copies of the main snapshots;
- replaces `Get-AccessTokenFor` with a lookup in the token snapshot by
  `([uri]$Resource).Host`.

Workers never call the real `Get-AccessTokenFor`. Tokens stay in memory only
and are never logged or written. After each collector call the worker records
the payload, any error message, entries added to its `$script:ApiLog`,
`$script:Limitations`, `$script:AccessRows`, keys added to
`$script:AccessEnvRead` and `$script:AgentAccess`, entries added to
`$script:DvTeamMembers` and `$script:DvMemberFailures`, and snapshots added to
`$script:DvTeams` and `$script:EnvFacts` for its own environment id only.

`Merge-DvResult` appends them to main state in target order: `ApiLog` entries
(so `api-log.csv` and `Add-ExpectedApiAnswer` see the same order),
`Limitations`, `EnvFacts` names for that environment, `AccessRows`,
`AccessEnvRead` keys, `DvTeams`, `DvTeamMembers`, `DvMemberFailures` and
`AgentAccess`. If the collector threw, partial entries are merged first and the
error is re-thrown from `Receive-DvResult`, so `Invoke-Step` records the same
"Check failed" finding as a sequential exception.

`Stop-DvBatch` sets a stop flag, waits briefly for workers, stops and disposes
any still running, and closes the pool.

### Shared limiter

`New-DvLimiter -MaxConcurrent <n> -Limit 6000 -WindowSeconds 300` returns a
synchronized hashtable `{ Lock; Max; Limit; WindowSeconds; InFlight; Starts;
PauseUntil }`.

`Wait-DvLimiterSlot $limiter` blocks until in-flight calls are below Max, the
number of starts in the last WindowSeconds is below Limit (expired entries are
dropped from the front of the queue), and UTC now is at or past `PauseUntil`.
Then it increments `InFlight` and enqueues the start time.

`Close-DvLimiterSlot $limiter -RetryAfter <seconds>` decrements `InFlight` and,
when RetryAfter is positive, moves `PauseUntil` to `now + RetryAfter` if that
is later.

`Invoke-Api` takes a slot immediately before each `Invoke-WebRequest` attempt
only when `$script:DvLimiter` is set, and releases it in `finally`. On HTTP 429
it passes the parsed `Retry-After` (the same parse as the existing retry wait)
to `Close-DvLimiterSlot`. In sequential mode `$script:DvLimiter` is `$null` and
`Invoke-Api` is unchanged.

One limiter is shared by all workers of one batch. The start queue lives for
one batch, which never spans steps.

### Console text and coverage

`Get-ScanForecast -Environments <n> [-Parallelism 1]` keeps the exact text at
1. Above 1 the minutes are divided by parallelism, rounded as today and never
below 1.

`Add-CoverageRecord` keeps the exact line for 1. Above 1 it says "up to N at a
time" instead of "one at a time" and passes `-Parallelism $script:DvParallelism`
to `Get-ScanForecast`.

### Test hooks

`$script:DvWorkerRunner`: when set, `Start-DvBatch` in parallel mode calls it
instead of starting runspaces:
`& $script:DvWorkerRunner $Targets $Collector $Limiter $Tokens $Context`.
It returns a hashtable keyed by lowercased environment id whose values are
record objects with the same shape a worker produces (payload, error, captured
lists). Tests use it to complete out of order, throw, and observe the limiter
and token snapshot without network access.

`$script:DvWorkerPrelude`: path to a script dot-sourced in each worker after the
main script. Tests use it to stub `Invoke-WebRequest` inside workers. It is
`$null` in normal runs.

### Amendments after the review of the branch

A fresh review of the whole branch found four differences from the promise of identical output and two ways to hang or leak, and a flaky test then showed a fifth defect; these changes supersede the text above where they overlap.

- **Settings reach the workers.** A worker loads its own copy of the script with default parameters, so `Get-DvWorkerSetting` hands it the values a collector reads (`-MaxAgentComponentsPerEnvironment`, `-MaxFlowDefinitionsPerEnvironment`, the team cap, the request timeout, the three API hosts and the secrets to keep out of error text) and the worker sets them after it loads the script. `Test-DataverseParallel.ps1` walks the functions a collector can reach and fails when one reads a parameter or script variable that is neither passed nor owned by the worker.
- **The final snapshot comes back.** Later steps change the team snapshot (member counts, guest state, administrator state) and the failure count that an earlier step made. A worker changes its own copy, so its record carries the final `$script:DvTeams` entry and `$script:DvMemberFailures` count of its own environment, and `Merge-DvResult` replaces the main runspace's entry (the worker started from a copy of it). Facts, team members and agent access are still merged only when new.
- **No shared copies.** Several workers that deep-copy the same objects at once lose members: PowerShell builds the member list of an object on first use, which is not safe across threads (about a third of the copies in a synthetic test came out without properties, and the multi-step test failed about one run in four). The main thread now makes every copy, one for each environment (a collector reads and changes only the facts, the team snapshot and the failure count of its own environment), and the worker that takes that environment is seeded with it alone. Team members (cached by team) and the agent rows are only read, so they are shared. This also ends the copy of every environment's state by every worker.
- **No process-wide flag.** A worker marks itself with a variable in its own runspace's global scope (tested by `Test-DvWorkerRunspace`) instead of setting `PPCS_DOTSOURCE`, which stayed set for the whole process and made a later run in the same session skip its review.
- **No wait without a worker.** `Receive-DvResult` stops waiting when no worker is running and the result is missing, and names the environment and the first worker error.
- **The token snapshot is renewed.** While it waits, the main thread asks its token cache again every `$script:DvTokenRefreshSeconds` (30 s) and writes a renewed token into the synchronized snapshot the workers read, so a batch that runs longer than the few minutes a token had left does not fail with HTTP 401. A worker still never signs in.

Known limits, left as they are: workers are quiet so throttle waits do not print, and a 429 without `Retry-After` pauses only the worker that got it.

## Failure modes covered

- A worker collector throws: partial entries are merged, the error surfaces
  from `Receive-DvResult`, remaining workers are stopped, and `Invoke-Step`
  records "Check failed".
- A token is missing for a host: the snapshot holds `$null` and the worker's
  `Invoke-Api` logs "No access token", as it does sequentially.
- HTTP 429 with `Retry-After` in one worker pauses all workers before their next
  request.
- More than 6,000 starts in 5 minutes: new requests wait for the oldest start to
  leave the window.
- Fewer environments than the parallelism: the pool size equals the target
  count.

## Testing

A new `tools\Test-DataverseParallel.ps1` (PowerShell 7, registered in
`validate.yml`) covers:

- parameter range and default;
- forecast and coverage wording (default unchanged, parallel wording exact);
- limiter concurrency, window and `Retry-After` pause with small limits;
- orchestrator with a fake runner: target order, out-of-order completion, merge
  order, token snapshot, worker error, progress lines;
- a real runspace pool with a prelude mock proving parity between parallelism 1
  and 4 for each of the eleven steps.

`Test-StepProgress.ps1`, `Test-Checkpoint.ps1`, `Test-EnvironmentCoverage.ps1`
and `Test-DocsConsistency.ps1` stay green.
