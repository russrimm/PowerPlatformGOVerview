# Parallel Dataverse Environment Reads Implementation Plan

> **For agentic workers:** REQUIRED SUB-SKILL: Use superpowers:subagent-driven-development or superpowers:executing-plans to implement this plan task-by-task. Steps use checkbox (`- [ ]`) syntax for tracking.

**Goal:** Add `-DataverseParallelism <n>` so the eleven Dataverse steps read up to n environments at a time inside each step, with identical output for every value and a shared limiter that honors Dataverse rate limits.

**Architecture:** Each step keeps its main-thread `foreach ($e in $targets)` loop, progress calls, after-loop aggregation and findings; the per-environment read moves into a `Get-Dv<Name>Read` collector. A batch orchestrator runs collectors inline at parallelism 1 (today's code path) or in a PowerShell 7 runspace pool, with a main-thread token snapshot, a shared limiter around `Invoke-WebRequest`, and an in-order merge into main script state.

**Tech Stack:** PowerShell 7 (`[runspacefactory]`, `[powershell]`, `System.Collections.Concurrent.ConcurrentQueue`, synced hashtables), script parsable by Windows PowerShell 5.1, Pester-free `tools\Test-*.ps1` harness.

**Spec:** `docs/superpowers/specs/2026-12-29-parallel-dataverse-environment-reads-design.md` (issue #62, draft PR #63, tracker T10-016)

## Global Constraints

- Add `[ValidateRange(1, 52)][int]$DataverseParallelism = 1`; at 1 calls, order, console text and output files are identical to today.
- Whole `Invoke-PPCSReview.ps1` stays parsable by Windows PowerShell 5.1: no ternary, `??`, `?.` or pipeline chains.
- Every `foreach ($e in $targets)` loop still starts with `Step-LoopProgress $progress`, has `$progress = Get-LoopProgress` in the same function, and the count of `Step-LoopProgress` calls equals the count of such loops (`Test-StepProgress.ps1`).
- Every `$script:` variable written inside a function is in `CheckpointState`, `CheckpointAppend` or `$notResults` (`Test-Checkpoint.ps1`).
- A new parameter needs `.PARAMETER` help and a README parameter-table row (`Test-DocsConsistency.ps1`).
- Every `tools\Test-*.ps1` is run by a `shell: pwsh` step in `.github\workflows\validate.yml`.
- Dataverse limits: at most 52 concurrent calls, at most 6,000 starts per user per 5 minutes, any `Retry-After` pauses every worker; never call the real `Get-AccessTokenFor` in a worker; tokens stay in memory and are never logged or written.
- No new external modules; findings, check IDs, caps, report layout, checkpoint fingerprint (`CheckpointParameters`), run-summary parameters and report parameter tables are unchanged.

## Review Focus

- A target with an empty or missing `Url` is among the targets: `Get-DvTokenSnapshot` skips it without calling `Get-AccessTokenFor` and never throws; inline mode behaves as today. (Test in Task 4.)
- `Receive-DvResult` is asked for an environment the runner never returned: it throws an error naming the environment instead of hanging or returning `$null`. (Test in Task 4.)
- A worker record carries `EnvFacts` or `DvTeams` for another environment: `Merge-DvResult` ignores foreign keys and never overwrites facts earlier steps already set. (Test in Task 4.)
- `-DataverseParallelism` exceeds the target count (including one target): the pool has one runspace per target, never zero. (Test in Task 5.)
- `Stop-DvBatch` runs while a worker is blocked or slow (an earlier worker threw): it returns within a few seconds, stops every running worker, and a second call is harmless. (Test in Task 5.)

---

### Task 1: Parameter, setting and test registration

**Files:**
- Modify: `Invoke-PPCSReview.ps1` (param block near `$MaxDataverseEnvironments` line 557; `.PARAMETER` help near line 389; top-level init near line 835), `README.md` (parameter table near line 625; line 617 range-check sentence), `.github/workflows/validate.yml` (beside `Test-StepProgress.ps1` at line 127)
- Test: `tools/Test-DataverseParallel.ps1` (new)

**Interfaces:**
- Consumes: nothing.
- Produces: parameter `[ValidateRange(1, 52)][int]$DataverseParallelism = 1`; `$script:DvParallelism` (int) set at top level from it.

- [ ] **Step 1: Write the failing test**

Create `tools/Test-DataverseParallel.ps1` with `#requires -Version 7.0`, the existing `Assert-That`/`$checks` pattern from `tools\Test-StepProgress.ps1`, dot-sourcing `Invoke-PPCSReview.ps1` with `$env:PPCS_DOTSOURCE = '1'` and setting `$script:Auth.TenantGuid = '00000000-0000-0000-0000-000000000000'`. Add:

```powershell
Assert-That ($DataverseParallelism -eq 1) "default is 1"
Assert-That ($script:DvParallelism -eq 1) "`$script:DvParallelism mirrors the default"
foreach ($bad in 0, 53) {
    $out = & $hostExe -NoProfile -Command "`$env:PPCS_DOTSOURCE = '1'; . '$quoted' -DataverseParallelism $bad 3>`$null" 2>&1 | Out-String
    Assert-That ($out -match 'DataverseParallelism') "-DataverseParallelism $bad is refused"
}
```

Register the file in `.github\workflows\validate.yml` after the `Test-StepProgress.ps1` step:

```yaml
      - name: Run parallel Dataverse read tests
        shell: pwsh
        run: .\tools\Test-DataverseParallel.ps1
```

- [ ] **Step 2: Run test to verify it fails**

Run: `pwsh -NoProfile -File .\tools\Test-DataverseParallel.ps1`
Expected: failure reporting `-DataverseParallelism` is not a recognized parameter (or default not 1).

- [ ] **Step 3: Implement the parameter and setting**

Add inline beside `$MaxDataverseEnvironments`: `[ValidateRange(1, 52)][int]$DataverseParallelism = 1,`. Add `.PARAMETER DataverseParallelism` help: "How many Dataverse environments each Dataverse check reads at once. Default 1, which reads them one after another exactly as before. A value up to 52 lets a check read several environments together; the output is the same, and requests stay inside Dataverse limits (at most 52 at once and 6,000 per user per 5 minutes, pausing on Retry-After)." Set `$script:DvParallelism = $DataverseParallelism` beside `$script:ApiTimeoutSeconds = $ApiTimeoutSec`. Add README row `| `-DataverseParallelism <n>` | 1 | Environments each Dataverse check reads at once, 1 to 52. Default 1 keeps sequential behavior; output is identical for any value. |` and add `-DataverseParallelism` to the range-checked list at line 617. If the README table has different columns, match its existing row shape.

- [ ] **Step 4: Run test to verify it passes**

Run: `pwsh -NoProfile -File .\tools\Test-DataverseParallel.ps1` and `pwsh -NoProfile -File .\tools\Test-DocsConsistency.ps1`
Expected: `PASS` in both, or the docs test lists only later-doc items.

- [ ] **Step 5: Commit**

`git add Invoke-PPCSReview.ps1 README.md .github/workflows/validate.yml tools/Test-DataverseParallel.ps1 && git commit -m "add -DataverseParallelism parameter and test registration"` (append the `Co-authored-by` trailer from the repo rule).

---

### Task 2: Forecast and coverage wording

**Files:**
- Modify: `Invoke-PPCSReview.ps1` (`Get-ScanForecast` line 1312, `Add-CoverageRecord` line 1306)
- Test: `tools/Test-DataverseParallel.ps1`

**Interfaces:**
- Consumes: `$script:DvParallelism`.
- Produces: `Get-ScanForecast -Environments <int> [-Parallelism <int>]` returning the same string format.

- [ ] **Step 1: Write the failing test**

```powershell
Assert-That ((Get-ScanForecast 84) -eq 'about 3,046 calls in all, about 13 to 25 minutes if a call takes 0.25 to 0.5 s') "default forecast unchanged"
Assert-That ((Get-ScanForecast 84 -Parallelism 4) -eq 'about 3,046 calls in all, about 3 to 6 minutes if a call takes 0.25 to 0.5 s') "parallel forecast divides by parallelism"
Assert-That ((Get-ScanForecast 84 -Parallelism 52) -match 'about 1 minute') "parallel forecast never below 1"
```

Set `$script:DvParallelism = 4`, call `Add-CoverageRecord -Key 'dataverse' -Step 'Dataverse checks' -Scanned 60 -Total 60 -Cap 0 -Parameter 'MaxDataverseEnvironments' -Announce` and capture stream 6 (`6>&1`): assert the line `  Dataverse checks will scan all 60 environments, up to 4 at a time: about 2,230 calls in all, about 2 to 5 minutes if a call takes 0.25 to 0.5 s. To limit it, run with -MaxDataverseEnvironments <n>.`; with `$script:DvParallelism = 1` assert the existing `one at a time` sentence from `tools\Test-EnvironmentCoverage.ps1:214-215`.

- [ ] **Step 2: Run test to verify it fails**

Run: `pwsh -NoProfile -File .\tools\Test-DataverseParallel.ps1`
Expected: `Get-ScanForecast` does not accept `-Parallelism`.

- [ ] **Step 3: Implement**

Add `[int]$Parallelism = 1` to `Get-ScanForecast`. Compute minutes as today; when `$Parallelism -gt 1`, divide both low and high by `$Parallelism`, round as today and floor each at 1; keep the `about $low` / `about $low to $high` and `minute`/`minutes` wording (singular `about 1 minute` when both are 1). In `Add-CoverageRecord`'s Announce branch, when `$script:DvParallelism -gt 1` write `"$Step will scan all $Total $units, up to $($script:DvParallelism) at a time: $(Get-ScanForecast $Total -Parallelism $script:DvParallelism). To limit it, run with -$Parameter <n>."`; otherwise keep the current line byte-for-byte.

- [ ] **Step 4: Run test to verify it passes**

Run: `pwsh -NoProfile -File .\tools\Test-DataverseParallel.ps1` and `pwsh -NoProfile -File .\tools\Test-EnvironmentCoverage.ps1`
Expected: PASS in both.

- [ ] **Step 5: Commit**

`git add Invoke-PPCSReview.ps1 tools/Test-DataverseParallel.ps1 && git commit -m "make scan forecast and coverage wording parallelism-aware"`

---

### Task 3: Shared limiter and Invoke-Api slot

**Files:**
- Modify: `Invoke-PPCSReview.ps1` (new helpers near `Invoke-Api` line 1952; top-level `$script:DvLimiter = $null` near line 835; `Invoke-Api` around line 1989 and its retry catch at 2014)
- Test: `tools/Test-DataverseParallel.ps1`

**Interfaces:**
- Consumes: nothing.
- Produces: `New-DvLimiter -MaxConcurrent <int> [-Limit 6000] [-WindowSeconds 300]` returning synchronized hashtable `{ Lock; Max; Limit; WindowSeconds; InFlight; Starts; PauseUntil }`; `Wait-DvLimiterSlot $Limiter`; `Close-DvLimiterSlot $Limiter [-RetryAfter <double>]`; `$script:DvLimiter` (`$null` in the main runspace, set only in workers and tests).

- [ ] **Step 1: Write the failing test**

```powershell
$l = New-DvLimiter -MaxConcurrent 1 -Limit 3 -WindowSeconds 1
Assert-That ($l -is [hashtable] -and $l.IsSynchronized) "limiter is a synchronized hashtable"
Wait-DvLimiterSlot $l; $sw = [Diagnostics.Stopwatch]::StartNew()
$t = [Threading.Tasks.Task]::Run([Action]{ Wait-DvLimiterSlot $l })
Start-Sleep -Milliseconds 150
Assert-That $t.IsCompleted -eq $false "second slot waits for the first release"
Close-DvLimiterSlot $l
$t.Wait(2000) | Out-Null
Assert-That ($t.IsCompleted -and $l.InFlight -eq 1) "waiting slot proceeds after release"
Close-DvLimiterSlot $l -RetryAfter 1
$sw.Restart(); Wait-DvLimiterSlot $l; Close-DvLimiterSlot $l
Assert-That ($sw.Elapsed.TotalMilliseconds -ge 800) "Retry-After pauses the next slot"
```

Window test with `-MaxConcurrent 10 -Limit 2 -WindowSeconds 1`: two waits immediate, third takes at least 800 ms. `Invoke-Api` test: set `$script:DvLimiter = New-DvLimiter -MaxConcurrent 1 -Limit 6000 -WindowSeconds 300`; override `Invoke-WebRequest` to fail once with status 429 and `Retry-After: 1` then succeed; stub `Start-Sleep` to a no-op; call `Invoke-Api -Name probe -Uri https://org.crm.dynamics.com/api/data/v9.2/roles -Resource https://org.crm.dynamics.com`; assert `$script:DvLimiter.InFlight -eq 0`, `PauseUntil -gt [DateTime]::UtcNow`, and the retry message still printed. Reset `$script:DvLimiter = $null` after.

- [ ] **Step 2: Run test to verify it fails**

Run: `pwsh -NoProfile -File .\tools\Test-DataverseParallel.ps1`
Expected: `New-DvLimiter` is not recognized.

- [ ] **Step 3: Implement**

`New-DvLimiter` returns `[hashtable]::Synchronized(@{ Lock = [object]::new(); Max = $MaxConcurrent; Limit = $Limit; WindowSeconds = $WindowSeconds; InFlight = 0; Starts = [System.Collections.Generic.Queue[DateTime]]::new(); PauseUntil = [DateTime]::MinValue })`. `Wait-DvLimiterSlot` loops under `[System.Threading.Monitor]::Enter($Limiter.Lock)` / `Exit` (release before sleeping): drop queue entries older than `WindowSeconds`, proceed only when `InFlight -lt Max`, `Starts.Count -lt Limit` and `[DateTime]::UtcNow -ge PauseUntil`; then `InFlight++`, enqueue `[DateTime]::UtcNow`; otherwise sleep 50 ms. `Close-DvLimiterSlot` under the lock decrements `InFlight` (minimum 0) and, when `RetryAfter -gt 0`, sets `PauseUntil = [DateTime]::UtcNow.AddSeconds($RetryAfter)` if later. In `Invoke-Api`, immediately before `$resp = Invoke-WebRequest @req` take a slot when `$script:DvLimiter` is set; release it after the attempt with `RetryAfter = 0`, or in the catch with `RetryAfter = (if status 429 then Get-RetryAfterSeconds $_ 0 else 0)`. Sequential `$script:DvLimiter` is `$null`, so `Invoke-Api` behaves unchanged.

- [ ] **Step 4: Run test to verify it passes**

Run: `pwsh -NoProfile -File .\tools\Test-DataverseParallel.ps1` and `pwsh -NoProfile -File .\tools\Test-ApiFailures.ps1`
Expected: PASS in both.

- [ ] **Step 5: Commit**

`git add Invoke-PPCSReview.ps1 tools/Test-DataverseParallel.ps1 && git commit -m "add shared Dataverse limiter and wire it into Invoke-Api"`

---

### Task 4: Batch orchestrator, token snapshot, merge and fake runner

**Files:**
- Modify: `Invoke-PPCSReview.ps1` (new functions near the team cache init line 5555; top-level `$script:DvWorkerRunner = $null`, `$script:DvWorkerPrelude = $null`)
- Test: `tools/Test-DataverseParallel.ps1`

**Interfaces:**
- Consumes: `New-DvLimiter`, `Wait-DvLimiterSlot`, `Close-DvLimiterSlot` (Task 3), `Get-AccessTokenFor`, `Add-EnvFact`, `Add-AccessRow` state.
- Produces:
  - `Get-DvTokenSnapshot -Targets @()` → hashtable host (lowercase) → token, calling `Get-AccessTokenFor "https://<host>"` once per distinct host in target order; targets with empty `Url` are skipped; hosts whose token is `$null` map to `$null`.
  - `Start-DvBatch -Targets @() -Collector '<name>' -Context @{}` → batch hashtable `{ Mode = 'Inline'|'Parallel'; Targets; Collector; Context; Results; Events; Stop; Tokens; Limiter; Workers; Pool; Stopped }`.
  - `Receive-DvResult $Batch $Env` → the payload object (or throws).
  - `Merge-DvResult $Record`; `Stop-DvBatch $Batch` (idempotent).
  - Worker record: `@{ EnvId; Payload; Error; ApiLog = @(); Limitations = @(); AccessRows = @(); AccessEnvRead = @(); AgentAccess = @{}; DvTeams = @{}; DvTeamMembers = @{}; DvMemberFailures = @{}; EnvFacts = @{} }` (`EnvFacts` holds names/values for its own environment only).
  - `$script:DvWorkerRunner`: when set, parallel `Start-DvBatch` calls `& $script:DvWorkerRunner $Targets $Collector $Limiter $Tokens $Context` instead of starting runspaces and stores the returned lower-env-id-keyed hashtable in `Results`.

- [ ] **Step 1: Write the failing test**

```powershell
# inline mode: collector runs on the main thread, no merge, exception propagates
$script:DvParallelism = 1
$batch = Start-DvBatch -Targets @($e1) -Collector 'Get-DvProbeRead' -Context @{}
Assert-That ($batch.Mode -eq 'Inline') "default batch is inline"
Assert-That ((Receive-DvResult $batch $e1).Tag -eq 'e1') "inline collector result returned"
Stop-DvBatch $batch; Stop-DvBatch $batch   # safe twice

# parallel with fake runner: out-of-order records merged in target order
$script:DvParallelism = 4
$script:DvWorkerRunner = { param($Targets,$Collector,$Limiter,$Tokens,$Context)
    Assert-That ($Tokens.Keys.Count -eq 2) "one token per distinct host"
    @{ 'id-3' = @{ EnvId = 'id-3'; Payload = [pscustomobject]@{ Tag = 'e3' }; ApiLog = @('3'); Limitations = @('L3'); EnvFacts = @{ F3 = 'v3' } }
       'id-1' = @{ EnvId = 'id-1'; Payload = [pscustomobject]@{ Tag = 'e1' }; ApiLog = @('1'); Limitations = @('L1'); EnvFacts = @{ F3 = 'v1' } }
       'id-2' = @{ EnvId = 'id-2'; Payload = [pscustomobject]@{ Tag = 'e2' }; ApiLog = @('2'); Limitations = @('L2'); EnvFacts = @{ F3 = 'v2' } } } }
$batch = Start-DvBatch -Targets @($e1,$e2,$e3) -Collector 'Get-DvProbeRead' -Context @{}
$tags = foreach ($e in @($e1,$e2,$e3)) { (Receive-DvResult $batch $e).Tag }
Assert-That ($tags -join ',') -eq 'e1,e2,e3' "payloads returned in target order"
Stop-DvBatch $batch
Assert-That (($script:ApiLog | ForEach-Object Name) -join ',') -eq '1,2,3' "ApiLog merged in target order"
Assert-That ($script:Limitations.Count -eq 3) "limitations merged"
Assert-That ($script:AccessRows.Count -eq 1) "access rows merged"
Assert-That ($script:AgentAccess['a1'].Published -eq $true) "agent access merged"
Assert-That ($script:EnvFacts['id-1']['F3'] -eq 'v3') "own env facts merged"
```

Additional tests: a record for `id-2` with `Error = 'boom'` and one `ApiLog` entry → `Receive-DvResult $batch $e2` throws `boom` after appending that entry; runner omits `id-2` → `Receive-DvResult` throws naming `$e2.Name`; a record for `id-1` carrying `EnvFacts` `'other'` and `DvTeams['id-9']` where main already has `EnvFacts['id-1']['Pre'] = 'keep'` → merge keeps `Pre`, ignores `other` and `id-9`; `Get-DvTokenSnapshot` with targets `[{Url='https://a.crm.dynamics.com'},{Url=''},{Url='https://b.crm.dynamics.com'},{Url='https://a.crm.dynamics.com'}]` calls overridden `Get-AccessTokenFor` with `https://a.crm.dynamics.com` then `https://b.crm.dynamics.com` only. Add the shared helpers `Reset-DvState`, `Get-DvStateSignature` (ConvertTo-Json of Findings, ApiLog, Limitations, AccessRows, AccessSource, EnvFacts, DvTeams, DvTeamMembers, DeepAgentRows, AgentAccess, Kpi, compressed, depth 8) and the global `Invoke-WebRequest` mock forwarding to `$global:DvMockResponse` used by later tasks.

- [ ] **Step 2: Run test to verify it fails**

Run: `pwsh -NoProfile -File .\tools\Test-DataverseParallel.ps1`
Expected: `Start-DvBatch` is not recognized.

- [ ] **Step 3: Implement**

Inline (`$script:DvParallelism -le 1`): batch `{ Mode = 'Inline'; Targets; Collector; Context }`; `Receive-DvResult` does `& $Batch.Collector $Env $Batch.Context`; `Stop-DvBatch` no-op. Parallel: token snapshot, limiter `New-DvLimiter -MaxConcurrent $script:DvParallelism`, then `$script:DvWorkerRunner` if set (records stored in `Results`); `Receive-DvResult` waits on the environment's `Events` entry (fake path: lookup `Results` by `([string]$Env.Id).ToLower()`, missing → throw `"No result for environment '$($Env.Name)' was produced by the batch runner."`), merges via `Merge-DvResult`, re-throws `$record.Error` as a `RuntimeException` after merging, returns `$record.Payload`. `Merge-DvResult` appends record lists to main `ApiLog`/`Limitations`/`AccessRows`; copies `AccessEnvRead` keys as `$true`, `AgentAccess` keys, `DvTeamMembers`, `DvMemberFailures`, `DvTeams` entries not already present; for `EnvFacts` calls `Add-EnvFact $Record.EnvId <name> <value>`. Top-level init sets `$script:DvWorkerRunner = $null`, `$script:DvWorkerPrelude = $null`. No `$script:` assignments inside functions beyond existing checkpointed state.

- [ ] **Step 4: Run test to verify it passes**

Run: `pwsh -NoProfile -File .\tools\Test-DataverseParallel.ps1`
Expected: PASS.

- [ ] **Step 5: Commit**

`git add Invoke-PPCSReview.ps1 tools/Test-DataverseParallel.ps1 && git commit -m "add Dataverse batch orchestrator with token snapshot, merge and fake runner hook"`

---

### Task 5: Worker runspace pool

**Files:**
- Modify: `Invoke-PPCSReview.ps1` (`Start-DvBatch`, `Receive-DvResult`, `Stop-DvBatch` parallel path when `$script:DvWorkerRunner` is `$null`)
- Test: `tools/Test-DataverseParallel.ps1`

**Interfaces:**
- Consumes: batch interfaces from Task 4; `$script:DvWorkerPrelude`; `$script:DvParallelism`; `Invoke-Api` and `$script:DvLimiter` from Task 3.
- Produces: real runspace execution of the same record shape; batch `Workers` (PowerShell instances), `Pool`, `Events` (lower env id → `ManualResetEventSlim`), `Stop` (synchronized `@{ Value = $false }`).

- [ ] **Step 1: Write the failing test**

Test `Set-DvWorkerMock` writes a temp prelude that defines `Invoke-WebRequest` forwarding to a deterministic handler (status 200, `Content = '{"value":[]}'` unless overridden) and a test collector `Get-DvProbeRead($Env, $Context)` that calls `Invoke-Api -Name "probe $($Env.Name)" -Uri "$($Env.Url)/api/data/v9.2/roles" -Resource $Env.Url` and returns `[pscustomobject]@{ Tag = $Env.Name; TokenSeen = (Get-AccessTokenFor $Env.Url) }`. Run with 4 targets and `-DataverseParallelism 4`: assert pool runspace count `4`, each payload tag matches, `TokenSeen` equals the snapshot token, `$script:ApiLog` Names are in target order, no stream-6 output emitted by workers, `$script:DvLimiter` stays `$null` in the main runspace, and `Stop-DvBatch` disposes all workers. Repeat with 2 targets and parallelism 52 → runspace count `2`; with 1 target → `1`. Review Focus: start a worker blocked in a long `Start-Sleep` in its prelude (6 s) with `-Parallelism 2`, call `Stop-DvBatch $batch` and assert it returns in under 3 s, workers are no longer `Running`, and a second `Stop-DvBatch` does not throw.

- [ ] **Step 2: Run test to verify it fails**

Run: `pwsh -NoProfile -File .\tools\Test-DataverseParallel.ps1`
Expected: batch has no `Pool`/`Workers`; test fails.

- [ ] **Step 3: Implement the pool**

In parallel mode without a runner: snapshot `$script:EnvFacts`, `$script:DvTeams`, `$script:DvTeamMembers`, `$script:DvMemberFailures`, `$script:DeepAgentRows` and `$Context.AgentView`; create `[runspacefactory]::CreateRunspacePool(1, $poolSize)` with `$poolSize = [Math]::Max(1, [Math]::Min($script:DvParallelism, $Targets.Count))`; build `[System.Collections.Concurrent.ConcurrentQueue[object]]` of targets; `Results` synchronized hashtable; one `ManualResetEventSlim` per lower env id; `Workers` PowerShell instances. Each worker is a scriptblock created from text with parameters `$ScriptPath, $Collector, $Queue, $Results, $Events, $Limiter, $Tokens, $Snapshots, $Prelude, $Stop`; it sets `$env:PPCS_DOTSOURCE = '1'`, dot-sources `Join-Path (Split-Path $ScriptPath -Parent) 'Invoke-PPCSReview.ps1'`, dot-sources `$Prelude` when set, sets `$script:Ui.Quiet = $true`, `$script:GetPropPaths = @{}`, `$script:DvLimiter = $Limiter`, seeds the copied caches from `$Snapshots` (`EnvFacts`, `DvTeams`, `DvTeamMembers`, `DvMemberFailures`, `AgentView`, `DeepAgentRows`), defines `Get-AccessTokenFor([string]$Resource)` returning `$Tokens[([uri]$Resource).Host.ToLower()]` or `$null`, then pulls targets from `$Queue` until empty or `$Stop.Value`. For each target it snapshots counts/keys of `ApiLog`, `Limitations`, `AccessRows`, `AccessEnvRead`, `AgentAccess`, `DvTeamMembers`, `DvMemberFailures`, `DvTeams`, `EnvFacts[envKey]`, calls `& $Collector $target $Context`, captures additions into a record (payload, error `$_.Exception.Message` on failure, diffs), stores `$Results[$envKey]`, and calls `$Events[$envKey].Set()`. `Receive-DvResult` waits on the event in 200 ms slices, throwing `"Environment '$($Env.Name)' did not produce a result."` if the batch was stopped before the event was set; it merges and returns as in Task 4. `Stop-DvBatch` sets `$Stop.Value = $true`, waits up to 5 s for workers, calls `.Stop()` on any still running, disposes each PowerShell instance, and closes and disposes the pool; guard with `Stopped` so a second call returns at once. `Invoke-WebRequest` is picked up inside workers from the dot-sourced script or the prelude override.

- [ ] **Step 4: Run test to verify it passes**

Run: `pwsh -NoProfile -File .\tools\Test-DataverseParallel.ps1`
Expected: PASS.

- [ ] **Step 5: Commit**

`git add Invoke-PPCSReview.ps1 tools/Test-DataverseParallel.ps1 && git commit -m "run Dataverse batch collectors in a runspace pool"`

---

### Task 6: Collector `Get-DvIntegrationRead` and `Test-DataverseIntegration`

**Files:**
- Modify: `Invoke-PPCSReview.ps1` (`Test-DataverseIntegration` lines 6747-6860; add `Get-DvIntegrationRead` before it)
- Test: `tools/Test-DataverseParallel.ps1`

**Interfaces:**
- Consumes: `Start-DvBatch`, `Receive-DvResult`, `Stop-DvBatch` (Tasks 4-5); existing helpers `Get-DataverseReadableTarget`, `Get-DataverseHeaders`, `Get-DataverseAnnotation`, `Invoke-Api`.
- Produces: `Get-DvIntegrationRead -Env $Env -Context $Context` → `[pscustomobject]` with `Endpoints`, `Variables`, `Publishers` (arrays), `EndpointsRead`, `VariablesRead`, `VariablesTotal`, `VariablesSecret`, `PublishersRead` (ints/bools as the old loop counters).

- [ ] **Step 1: Write the failing test**

Add `Test-DvParity -Label 'Test-DataverseIntegration' -Action { Test-DataverseIntegration -EnvMap $testEnvs }` that runs the step with `$script:DvParallelism = 1` (inline, global mock) and `4` (pool, prelude mock), resetting state and comparing `Get-DvStateSignature`; assert `Get-DvStateSignature` contains the step's findings (non-empty) and `Get-Command Get-DvIntegrationRead` exists. Use the standard mock: `organizations` returns one enabled org; `serviceendpoints`, `environmentvariabledefinitions` (one secret type) and `solutions` return one row each.

- [ ] **Step 2: Run test to verify it fails**

Run: `pwsh -NoProfile -File .\tools\Test-DataverseParallel.ps1`
Expected: `Get-DvIntegrationRead` not found; parallel run's findings/API log differ from sequential because the step does not use the batch.

- [ ] **Step 3: Implement**

Move the per-environment body of the loop at line 6758 into `Get-DvIntegrationRead`, doing the same three `Invoke-Api` reads and building the three row arrays and counters; it must not call `Add-Finding`, `Add-AccessSource`, `Add-Limitation` after the loop or set `$script:` state. In `Test-DataverseIntegration` keep `foreach ($e in $targets) { Step-LoopProgress $progress; ... }`, wrap the loop in `try { $batch = Start-DvBatch -Targets $targets -Collector 'Get-DvIntegrationRead' -Context @{ AgentView = $script:AgentView }; foreach ($e in $targets) { Step-LoopProgress $progress; $p = Receive-DvResult $batch $e; <append $p rows, add counters> } } finally { Stop-DvBatch $batch }`; keep findings and `Add-Limitation` after the loop unchanged. The original `Write-Verbose` catch messages stay in the collector.

- [ ] **Step 4: Run test to verify it passes**

Run: `pwsh -NoProfile -File .\tools\Test-DataverseParallel.ps1` and `pwsh -NoProfile -File .\tools\Test-StepProgress.ps1`
Expected: PASS in both (`Test-DataverseIntegration: n of 4 environments done` lines unchanged at parallelism 1).

- [ ] **Step 5: Commit**

`git add Invoke-PPCSReview.ps1 tools/Test-DataverseParallel.ps1 && git commit -m "read Dataverse service endpoints and variables in parallel"`

---

### Task 7: Collector `Get-DvApplicationUserRead` and `Test-DataverseApplicationUser`

**Files:**
- Modify: `Invoke-PPCSReview.ps1` (`Test-DataverseApplicationUser` lines 6702-6745; add `Get-DvApplicationUserRead` before it)
- Test: `tools/Test-DataverseParallel.ps1`

**Interfaces:**
- Consumes: batch functions; `Get-DataverseReadableTarget`, `Get-DataverseHeaders`, `Invoke-Api`, `Add-ApplicationUserAccess`, `Add-AccessEnvironment`.
- Produces: `Get-DvApplicationUserRead -Env $Env -Context $Context` → `Rows` (array), `Read`, `Cut`, `NoRoles` (ints).

- [ ] **Step 1: Write the failing test**

Add parity entry `Test-DataverseApplicationUser` with the mock returning one enabled application user with a `systemuserroles_association` role; assert sequential and parallel `Get-DvStateSignature` equal, `Get-Command Get-DvApplicationUserRead` exists, and `$script:AccessRows` is non-empty in the sequential run.

- [ ] **Step 2: Run test to verify it fails**

Run: `pwsh -NoProfile -File .\tools\Test-DataverseParallel.ps1`
Expected: `Get-DvApplicationUserRead` not found.

- [ ] **Step 3: Implement**

Move the loop body (line 6711) into `Get-DvApplicationUserRead`, including both `systemusers` reads (`-NoServerRetry`, the 400 fallback without roles), `Add-AccessEnvironment '5.4' $e`, and the per-user `Add-ApplicationUserAccess` calls and row building; return rows and counters. Rewire `Test-DataverseApplicationUser` to the `try { Start-DvBatch ... foreach ($e in $targets) { Step-LoopProgress $progress; $p = Receive-DvResult $batch $e; <accumulate> } } finally { Stop-DvBatch $batch }` shape; keep `Add-AccessSource '5.4'` and findings after the loop.

- [ ] **Step 4: Run test to verify it passes**

Run: `pwsh -NoProfile -File .\tools\Test-DataverseParallel.ps1`
Expected: PASS.

- [ ] **Step 5: Commit**

`git add Invoke-PPCSReview.ps1 tools/Test-DataverseParallel.ps1 && git commit -m "read Dataverse application users in parallel"`

---

### Task 8: Collector `Get-DvAgentAccessRead` and `Test-AgentAccessControl`

**Files:**
- Modify: `Invoke-PPCSReview.ps1` (`Test-AgentAccessControl` lines 5993-6085; add `Get-DvAgentAccessRead` before it)
- Test: `tools/Test-DataverseParallel.ps1`

**Interfaces:**
- Consumes: batch functions; `Get-DataverseTargets`, `Get-DataverseHeaders`, `Invoke-Api`, `$script:EnvFacts`, `$script:DeepAgentRows`, `$script:AgentView`.
- Produces: `Get-DvAgentAccessRead -Env $Env -Context $Context` → `Rows` (array), `Failed`, `Read` (ints). Writes `$script:AgentAccess[$agentId]` entries inside the collector (captured and merged by the worker).

- [ ] **Step 1: Write the failing test**

Add parity entry `Test-AgentAccessControl` with the mock returning one bot row (`botid` `bot-1`, `Published`: `publishedon` set, `accesscontrolpolicy = 1`, `authenticationmode = 2`, `authenticationtrigger = 1`); assert sequential vs parallel signatures equal (including `$script:AgentAccess['bot-1'].MultiTenant -eq $false`) and `Get-Command Get-DvAgentAccessRead` exists.

- [ ] **Step 2: Run test to verify it fails**

Run: `pwsh -NoProfile -File .\tools\Test-DataverseParallel.ps1`
Expected: `Get-DvAgentAccessRead` not found.

- [ ] **Step 3: Implement**

Move the loop body (line 6009, including `$view` built from `$Context.AgentView`/`$script:AgentView` and `$deep` from `$script:DeepAgentRows`) into `Get-DvAgentAccessRead`; keep the `bots` query and `$script:AgentAccess[$id] = @{ MultiTenant = ...; SignInAsNeeded = ...; Published = ... }` assignment. Do not add findings in the collector. Rewire `Test-AgentAccessControl` to the batch loop (`-Context @{ AgentView = $AgentView }`); findings 9.1 stay after the loop using the accumulated rows.

- [ ] **Step 4: Run test to verify it passes**

Run: `pwsh -NoProfile -File .\tools\Test-DataverseParallel.ps1`
Expected: PASS.

- [ ] **Step 5: Commit**

`git add Invoke-PPCSReview.ps1 tools/Test-DataverseParallel.ps1 && git commit -m "read Dataverse agent access settings in parallel"`

---

### Task 9: Collector `Get-DvAgentRead` and `Test-DeepAgents`

**Files:**
- Modify: `Invoke-PPCSReview.ps1` (`Test-DeepAgents` lines 5861-5992; add `Get-DvAgentRead` before it)
- Test: `tools/Test-DataverseParallel.ps1`

**Interfaces:**
- Consumes: batch functions; `Get-DataverseTargets`, `Get-DataverseHeaders`, `Invoke-Api`, `Add-Limitation`, `$script:AgentView`.
- Produces: `Get-DvAgentRead -Env $Env -Context $Context` → `Rows`, `SecretRows` (arrays), `Failed`, `Scanned` (ints).

- [ ] **Step 1: Write the failing test**

Add parity entry `Test-DeepAgents` (called as `Test-DeepAgents -EnvMap $testEnvs -AgentView @()`) with the mock returning one bot (`bot-1`) and one botcomponent (`componenttype` 1, YAML text with an HTTP node); assert signatures equal, `$script:DeepAgentRows.Count -eq 1`, and `Get-Command Get-DvAgentRead` exists.

- [ ] **Step 2: Run test to verify it fails**

Run: `pwsh -NoProfile -File .\tools\Test-DataverseParallel.ps1`
Expected: `Get-DvAgentRead` not found.

- [ ] **Step 3: Implement**

Move the loop body at line 5871 (Test-DataverseUnreachable check, `bots` with `bots basic` fallback, truncation `Add-Limitation` calls, `botcomponents`, row building from `$Context.AgentView` or `$script:AgentView`) into `Get-DvAgentRead`; return rows with `SecretRows`. Keep `$script:DeepAgentRows = $rows.ToArray()`, `$script:Kpi['Autonomous agents']` and findings 9.7-11.8 after the loop on the main thread. Rewire to the batch loop with `-Context @{ AgentView = $AgentView }`.

- [ ] **Step 4: Run test to verify it passes**

Run: `pwsh -NoProfile -File .\tools\Test-DataverseParallel.ps1`
Expected: PASS.

- [ ] **Step 5: Commit**

`git add Invoke-PPCSReview.ps1 tools/Test-DataverseParallel.ps1 && git commit -m "read Dataverse agent components in parallel"`

---

### Task 10: Collector `Get-DvFlowRead` and `Test-DeepFlows`

**Files:**
- Modify: `Invoke-PPCSReview.ps1` (`Test-DeepFlows` lines 6101-6201; add `Get-DvFlowRead` before it)
- Test: `tools/Test-DataverseParallel.ps1`

**Interfaces:**
- Consumes: batch functions; `Get-DataverseTargets`, `Get-DataverseHeaders`, `Invoke-Api`, `Add-Limitation`.
- Produces: `Get-DvFlowRead -Env $Env -Context $Context` → `HttpTriggers`, `Secrets`, `External`, `Suspicious`, `SecretActions`, `PlainHttp` (arrays), `SecretUnread`, `Total`, `Failed`, `Scanned` (ints).

- [ ] **Step 1: Write the failing test**

Add parity entry `Test-DeepFlows` with the mock returning two workflows (`category = 5`, `type = 1`, `clientdata` JSON with an HTTP trigger and a plain HTTP action); assert signatures equal, `$script:Limitations` includes the capped line when the mock returns a truncated page, and `Get-Command Get-DvFlowRead` exists.

- [ ] **Step 2: Run test to verify it fails**

Run: `pwsh -NoProfile -File .\tools\Test-DataverseParallel.ps1`
Expected: `Get-DvFlowRead` not found.

- [ ] **Step 3: Implement**

Move the loop body at line 6111 (`Test-DataverseUnreachable`, the `workflows` query with `Prefer: odata.maxpagesize=50`, truncation `Add-Limitation`, flow classification into the six arrays and counters) into `Get-DvFlowRead`. Keep the `scanned -eq 0` finding and findings 8.2/8.x after the loop. Rewire to the batch loop (`-Context @{ AgentView = $script:AgentView }`).

- [ ] **Step 4: Run test to verify it passes**

Run: `pwsh -NoProfile -File .\tools\Test-DataverseParallel.ps1`
Expected: PASS.

- [ ] **Step 5: Commit**

`git add Invoke-PPCSReview.ps1 tools/Test-DataverseParallel.ps1 && git commit -m "read Dataverse flow definitions in parallel"`

---

### Task 11: Collector `Get-DvOrganizationRead` and `Test-Dataverse`

**Files:**
- Modify: `Invoke-PPCSReview.ps1` (`Test-Dataverse` lines 4451-4576; add `Get-DvOrganizationRead` before it)
- Test: `tools/Test-DataverseParallel.ps1`

**Interfaces:**
- Consumes: batch functions; `Get-DataverseTargets`, `Get-DataverseHeaders`, `Invoke-Api`, `Add-EnvFact`, `Add-AccessRow`, `Get-TeamRoleHolder`, `Get-TranscriptDeletionJob`.
- Produces: `Get-DvOrganizationRead -Env $Env -Context $Context` → `Audit`, `Admins`, `Transcripts`, `Solutions` (arrays), `Blocked`, `AdminRead`, `TeamPartial`, `ViaTeam` (ints/bools).

- [ ] **Step 1: Write the failing test**

Add parity entry `Test-Dataverse` with the mock returning an accessible org, one enabled System Administrator user and one direct role holder, one transcript count row, one managed and one unmanaged solution; assert signatures equal (findings 6.4/16.3/6.1/6.5/13.1, `$script:AccessRows` with source `6.1`, `EnvFacts` `DvAccess`, `DvAudit`, `SysAdmins`), and `Get-Command Get-DvOrganizationRead` exists. Add a second mock where `organizations` returns 403 for one environment and assert both runs record `DvAccess = $false`, the same blocked limitation, and the same refusal text.

- [ ] **Step 2: Run test to verify it fails**

Run: `pwsh -NoProfile -File .\tools\Test-DataverseParallel.ps1`
Expected: `Get-DvOrganizationRead` not found.

- [ ] **Step 3: Implement**

Move the loop body at line 4458 (organization query with `organization basic` fallback, `Add-EnvFact` `DvAccess`/`DvAudit`/`SysAdmins`, `System Administrator` roles query with direct admin rows and `Add-AccessRow '6.1'`, `Get-TeamRoleHolder` try/catch, `conversationtranscripts` + `Get-TranscriptDeletionJob`, solutions read) into `Get-DvOrganizationRead`. A blocked environment returns `Blocked = 1` with empty arrays; a team-role exception sets `TeamPartial = 1` and `Write-Verbose` as before. Keep `Add-AccessSource '6.1'`, the blocked `Add-Limitation` and findings after the loop; `$viaTeam` comes from the payload sums. Rewire to the batch loop (`-Context @{ AgentView = $script:AgentView }`).

- [ ] **Step 4: Run test to verify it passes**

Run: `pwsh -NoProfile -File .\tools\Test-DataverseParallel.ps1` and `pwsh -NoProfile -File .\tools\Test-StepProgress.ps1`
Expected: PASS in both.

- [ ] **Step 5: Commit**

`git add Invoke-PPCSReview.ps1 tools/Test-DataverseParallel.ps1 && git commit -m "read Dataverse organization, admins and solutions in parallel"`

---

### Task 12: Collector `Get-DvEnvironmentSecurityRead` and `Test-DataverseEnvironmentSecurity`

**Files:**
- Modify: `Invoke-PPCSReview.ps1` (`Test-DataverseEnvironmentSecurity` lines 4610-4765; add `Get-DvEnvironmentSecurityRead` before it)
- Test: `tools/Test-DataverseParallel.ps1`

**Interfaces:**
- Consumes: batch functions; `Get-DataverseTargets`, `Get-DataverseHeaders`, `Get-DataverseOrgSecurity`, `Add-EnvFact`, `$script:EnvFacts`.
- Produces: `Get-DvEnvironmentSecurityRead -Env $Env -Context $Context` → `Row` (`$null` when skipped), `Read` (string array of group names), `Skipped` (bool).

- [ ] **Step 1: Write the failing test**

Add parity entry `Test-DataverseEnvironmentSecurity`: first run the `Test-Dataverse` mock (or seed `$script:EnvFacts` with `DvAccess = $true`) and the org security mock returning network/guest/web settings; assert signatures equal, `$readBy` totals included in a 6.6 finding, and `Get-Command Get-DvEnvironmentSecurityRead` exists; a target with `DvAccess = $false` is skipped identically in both modes.

- [ ] **Step 2: Run test to verify it fails**

Run: `pwsh -NoProfile -File .\tools\Test-DataverseParallel.ps1`
Expected: `Get-DvEnvironmentSecurityRead` not found.

- [ ] **Step 3: Implement**

Move the loop body at line 4668 (`DvAccess` skip, `Get-DataverseOrgSecurity`, empty `Read` skip, row construction and `Add-EnvFact $e.Id 'GuestRestricted' ...`) into `Get-DvEnvironmentSecurityRead`, putting the `$onOff`/`$csp`/`$timeout` scriptblocks inside the collector or leaving them file-scope as they are today. Keep `$script:Auth.AppOnly`, `$readBy` accumulation, `$skipped` and findings after the loop. Rewire to the batch loop (`-Context @{ AgentView = $script:AgentView }`).

- [ ] **Step 4: Run test to verify it passes**

Run: `pwsh -NoProfile -File .\tools\Test-DataverseParallel.ps1`
Expected: PASS.

- [ ] **Step 5: Commit**

`git add Invoke-PPCSReview.ps1 tools/Test-DataverseParallel.ps1 && git commit -m "read Dataverse environment security settings in parallel"`

---

### Task 13: Collector `Get-DvAccessRead` and `Test-DataverseAccess`

**Files:**
- Modify: `Invoke-PPCSReview.ps1` (`Test-DataverseAccess` lines 6202-6334; add `Get-DvAccessRead` before it)
- Test: `tools/Test-DataverseParallel.ps1`

**Interfaces:**
- Consumes: batch functions; `Get-DataverseTargets`, `Get-DataverseHeaders`, `Invoke-Api`, `Add-AccessRow`, `Add-AccessEnvironment`, `Add-DataverseTeamMemberCount`, `Get-DataverseTeamSnapshot`, `Get-TeamRoleHolder`, `Get-TeamMemberText`, `$script:EnvFacts`, `$script:DvTeams`.
- Produces: `Get-DvAccessRead -Env $Env -Context $Context` → `Makers`, `Guests`, `AppAdmins`, `Viewers` (arrays), `Ok`, `ViewersRead`, `ViewersNoTeams`, `MakerTeamPartial`, `GuestCut` (ints).

- [ ] **Step 1: Write the failing test**

Add parity entry `Test-DataverseAccess` with the mock returning roles with a direct Environment Maker user, a team holding Bot Transcript Viewer with one member, an application user System Administrator, and two guest users; assert signatures equal (including `$script:AccessEnvRead['3.3|id-1'] -eq $true`, `$script:AccessRows` sources `3.3`, `5.4`, `6.5`, and `$script:DvTeams['id-1']` present), and `Get-Command Get-DvAccessRead` exists.

- [ ] **Step 2: Run test to verify it fails**

Run: `pwsh -NoProfile -File .\tools\Test-DataverseParallel.ps1`
Expected: `Get-DvAccessRead` not found.

- [ ] **Step 3: Implement**

Move the loop body at line 6213 into `Get-DvAccessRead`: roles query with expanded direct users/teams, app-admin and maker rows with their `Add-AccessRow` calls, Production-only `Get-TeamRoleHolder` try/catch (`MakerTeamPartial`), guest query (`-Paged -MaxPages 2`, `GuestCut` on truncation), `Bot Transcript Viewer` query with the 400 users-only fallback (`ViewersNoTeams`), direct viewer rows, team viewers with the lazy `Get-DataverseTeamSnapshot` + `Add-DataverseTeamMemberCount` try/catch and `Add-AccessRow '6.5' ... 'Group'|'Team' ... '' $tid`, and `Add-AccessEnvironment '3.3' $e` on a successful roles read. Keep `Add-AccessSource '3.3'`, `Add-AccessSource '6.5'`, findings 6.5/3.3/5.7/5.4 and the guest-cut `Add-Limitation` after the loop. Rewire to the batch loop (`-Context @{ AgentView = $script:AgentView }`).

- [ ] **Step 4: Run test to verify it passes**

Run: `pwsh -NoProfile -File .\tools\Test-DataverseParallel.ps1`
Expected: PASS.

- [ ] **Step 5: Commit**

`git add Invoke-PPCSReview.ps1 tools/Test-DataverseParallel.ps1 && git commit -m "read Dataverse access roles, guests and viewers in parallel"`

---

### Task 14: Collector `Get-DvTeamRead` and `Test-DataverseTeam`

**Files:**
- Modify: `Invoke-PPCSReview.ps1` (`Test-DataverseTeam` lines 6407-6540; add `Get-DvTeamRead` before it); `tools/Test-Checkpoint.ps1` only if a new `$script:` write inside a function needs `$notResults` (it should not)
- Test: `tools/Test-DataverseParallel.ps1`

**Interfaces:**
- Consumes: batch functions; `Get-DataverseReadableTarget`, `Get-DataverseTeamSnapshot`, `Add-DataverseTeamMemberCount`, `Add-DataverseTeamAdministratorState`, `Add-DataverseGuestTeam`, `Add-EnvFact`, `$script:DvTeams`, `$script:EnvFacts`.
- Produces: `Get-DvTeamRead -Env $Env -Context $Context` → `EnvRows`, `TeamRows`, `PrivRows` (arrays) plus the per-environment counters the loop increments (`ListRead`, `ListCapped`, `PrivUnread`, `GuestUnread`, `TeamTotal`, `EmptyTotal`, `AdminOff`, `Largest`, `PartialAny`, `KnownTotal`, `UnknownTotal`, `CountGaps`, `GuestUnread`, `PrivilegedDefault`, `PrivilegedGuest`).

- [ ] **Step 1: Write the failing test**

Add parity entry `Test-DataverseTeam` with the mock returning two teams (one with a membership type, one without), one privileged direct role holder, and one guest team; assert signatures equal (including `$script:DvTeams['id-1'].CountsRead`, `$script:EnvFacts['id-1']['DefaultTeamPrivileged']`, findings 6.2/6.x and the capped/count-gap limitations), and `Get-Command Get-DvTeamRead` exists. Also assert the post-loop `$unreadSnaps` limitation text is identical in both modes.

- [ ] **Step 2: Run test to verify it fails**

Run: `pwsh -NoProfile -File .\tools\Test-DataverseParallel.ps1`
Expected: `Get-DvTeamRead` not found.

- [ ] **Step 3: Implement**

Move the loop body at line 6417 into `Get-DvTeamRead`: `Get-DataverseTeamSnapshot`, the try block with `Add-DataverseTeamMemberCount` and `Add-DataverseTeamAdministratorState` when teams exist, env/team/privileged row building with the `Sort`/`Row` wrapper, `Add-DataverseGuestTeam` when privileged teams exist, `Add-EnvFact` `DefaultTeamPrivileged`/`GuestTeamPrivileged`, and the `Write-Verbose` catch. Snapshot-related writes land in the worker's `$script:DvTeams` and are merged by key. Keep `Add-Limitation` calls using `$listCapped`/`$countGaps`/`$unreadSnaps` and findings 6.2 etc. after the loop; `$unreadSnaps` runs on the main thread after all results merged. Rewire to the batch loop (`-Context @{ AgentView = $script:AgentView }`).

- [ ] **Step 4: Run test to verify it passes**

Run: `pwsh -NoProfile -File .\tools\Test-DataverseParallel.ps1`, `pwsh -NoProfile -File .\tools\Test-Checkpoint.ps1` and `pwsh -NoProfile -File .\tools\Test-StepProgress.ps1`
Expected: PASS in all three.

- [ ] **Step 5: Commit**

`git add Invoke-PPCSReview.ps1 tools/Test-DataverseParallel.ps1 && git commit -m "read Dataverse teams and team membership in parallel"`

---

### Task 15: Collector `Get-DvStructureRead` and `Test-DataverseStructure`

**Files:**
- Modify: `Invoke-PPCSReview.ps1` (`Test-DataverseStructure` lines 6542-6644; add `Get-DvStructureRead` before it)
- Test: `tools/Test-DataverseParallel.ps1`

**Interfaces:**
- Consumes: batch functions; `Get-DataverseReadableTarget`, `Get-DataverseHeaders`, `Get-DataverseTeamSnapshot`, `Invoke-Api`, `$script:DvTeams`.
- Produces: `Get-DvStructureRead -Env $Env -Context $Context` → `BuRows`, `CsRows` (arrays), `Columns`, `Tables` (hashtables keyed as today), and the per-environment flags/counters (`BuRead`, `ProdRead`, `ProdRootOnly`, `UnitTotal`, `CsRead`, `ProdCsRead`, `ProdNoProfile`, `ProfileTotal`, `PermCut`).

- [ ] **Step 1: Write the failing test**

Add parity entry `Test-DataverseStructure` with the mock returning two business units with grouped user counts, one team snapshot, one field security profile with one field permission, and one 400 fallback for the expanded profile query; assert signatures equal (including `$script:Findings` 6.3 family, `$columns`/`$tables` totals reflected in the finding, and `Write-Verbose` catches not leaking into stream 6), and `Get-Command Get-DvStructureRead` exists.

- [ ] **Step 2: Run test to verify it fails**

Run: `pwsh -NoProfile -File .\tools\Test-DataverseParallel.ps1`
Expected: `Get-DvStructureRead` not found.

- [ ] **Step 3: Implement**

Move the loop body at line 6551 (both try blocks: business units, grouped `systemusers` FetchXML with `-NoServerRetry`, `Get-DataverseTeamSnapshot`, `$teamsKnown`, BU rows; field security profiles with the 400 basic fallback, `fieldpermissions`, `$columns`/`$tables` keyed `"$($e.Id)|..."`, CS rows; `Write-Verbose` catches) into `Get-DvStructureRead`. Keep all `Write-Verbose` messages. Findings 6.3 etc. stay after the loop. Rewire to the batch loop (`-Context @{ AgentView = $script:AgentView }`).

- [ ] **Step 4: Run test to verify it passes**

Run: `pwsh -NoProfile -File .\tools\Test-DataverseParallel.ps1`
Expected: PASS.

- [ ] **Step 5: Commit**

`git add Invoke-PPCSReview.ps1 tools/Test-DataverseParallel.ps1 && git commit -m "read Dataverse business units and column security in parallel"`

---

### Task 16: Collector `Get-DvAuthorRoleRead` and `Test-DataverseAuthorRole`

**Files:**
- Modify: `Invoke-PPCSReview.ps1` (`Test-DataverseAuthorRole` lines 6646-6700; add `Get-DvAuthorRoleRead` before it)
- Test: `tools/Test-DataverseParallel.ps1`

**Interfaces:**
- Consumes: batch functions; `Get-DataverseReadableTarget`, `Get-DataverseHeaders`, `Invoke-Api`, `Get-DataverseTeamSnapshot`, `Add-DataverseTeamMemberCount`, `$script:DvTeams`.
- Produces: `Get-DvAuthorRoleRead -Env $Env -Context $Context` → `Rows` (array), `Read` (int), `Highest` (hashtable role label → highest user count text/number as the old `$highest`).

- [ ] **Step 1: Write the failing test**

Add parity entry `Test-DataverseAuthorRole` with the mock returning team snapshots with `PrivRead = $true` and two teams, and `systemusers` count responses (`@odata.count` 3 for System Administrator, 5000 for Bot Author, absent for others); assert signatures equal (including role rows, findings 9.x, `$highest` values) and `Get-Command Get-DvAuthorRoleRead` exists.

- [ ] **Step 2: Run test to verify it fails**

Run: `pwsh -NoProfile -File .\tools\Test-DataverseParallel.ps1`
Expected: `Get-DvAuthorRoleRead` not found.

- [ ] **Step 3: Implement**

Move the loop body at line 6661 (snapshot + `Add-DataverseTeamMemberCount` try/catch, the five role queries with `-NoServerRetry`, `Format-AtLeast`, `Highest`, team sums from `$snap.Teams`, `Read` counting, row building) into `Get-DvAuthorRoleRead`; keep `$roles` file/step-scope data accessible to the collector (pass it in `$Context.Roles` or read the same literal). Keep findings and `$notRead` messaging after the loop. Rewire to the batch loop (`-Context @{ AgentView = $script:AgentView }`).

- [ ] **Step 4: Run test to verify it passes**

Run: `pwsh -NoProfile -File .\tools\Test-DataverseParallel.ps1`
Expected: PASS.

- [ ] **Step 5: Commit**

`git add Invoke-PPCSReview.ps1 tools/Test-DataverseParallel.ps1 && git commit -m "read Dataverse agent author roles in parallel"`

---

### Task 17: Documentation, changelog and full checks

**Files:**
- Modify: `README.md` (lines 235, 632, 643-645, 649, 673, 1282, 1306), `docs/troubleshooting.md` (lines 108, 149), `CONTRIBUTING.md` (line 27), `CHANGELOG.md` (`## 2.3.1 - unreleased` → `### Added`)
- Test: existing suites

**Interfaces:**
- Consumes: all prior tasks.
- Produces: user-facing documentation of `-DataverseParallelism`.

- [ ] **Step 1: Update docs**

README: add a paragraph in the Dataverse section: `-DataverseParallelism <n>` (1 to 52, default 1) reads up to n environments at once inside each Dataverse step; steps still run one after another; at default 1 nothing changes; output is the same for every value; requests stay within Dataverse limits (at most 52 concurrent, 6,000 per user per 5 minutes, and a `Retry-After` from any environment pauses every in-flight read before the next request). Replace the fixed "one at a time" quotes at 643-645 with a note that the line shows the default and that `-DataverseParallelism` wording says "up to N at a time" with a scaled estimate; keep the default quote as the default example. At 632 and 1282 mention the optional parallelism; at 1306 the announcement note; at 673 the Dataverse table row notes per-environment reads can run in parallel. `docs/troubleshooting.md`: note that `-DataverseParallelism` only changes wording/throughput, not what is read. `CONTRIBUTING.md`: the loop-progress contract applies to the main-thread `foreach ($e in $targets)` loops; collector bodies moved out are exempt. `CHANGELOG.md`: under `### Added` for 2.3.1 add `-DataverseParallelism` with a `<details><summary>Details</summary>` block describing the range, default, identical output and limits.

- [ ] **Step 2: Run the focused docs tests**

Run: `pwsh -NoProfile -File .\tools\Test-DocsConsistency.ps1; pwsh -NoProfile -File .\tools\Test-ReadmeCoverage.ps1; pwsh -NoProfile -File .\tools\Test-TestPolicy.ps1`
Expected: PASS in all three.

- [ ] **Step 3: Run all Dataverse-touching tests**

Run: `pwsh -NoProfile -File .\tools\Test-DataverseParallel.ps1; pwsh -NoProfile -File .\tools\Test-StepProgress.ps1; pwsh -NoProfile -File .\tools\Test-Checkpoint.ps1; pwsh -NoProfile -File .\tools\Test-EnvironmentCoverage.ps1; pwsh -NoProfile -File .\tools\Test-ApiFailures.ps1; pwsh -NoProfile -File .\tools\Test-ApiPaging.ps1`
Expected: PASS in all six.

- [ ] **Step 4: Commit**

`git add README.md docs/troubleshooting.md CONTRIBUTING.md CHANGELOG.md && git commit -m "document -DataverseParallelism"`
