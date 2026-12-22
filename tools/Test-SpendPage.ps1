#requires -Version 7.0
<#
.SYNOPSIS
    Checks the Spend and capacity page, its CSV files and its Word and PowerPoint sections against made-up tenants.

.DESCRIPTION
    Loads Invoke-PPCSReview.ps1 without a tenant (PPCS_DOTSOURCE), answers every web call from a mock and runs the real collection steps (tenant capacity and billing policies,
    credit entitlements per environment, credit consumption, licenses, spending policies), then checks that:
      1. the model adds up what the steps read (capacity by type, entitlements per environment, Copilot credits billed and not billed, license SKUs, billing and spending policies)
         and agrees with findings 15.2, 15.3 and 18.9 and with the KPIs they set;
      2. the Copilot Credit usage report is requested only when the older entitlement insight is refused, and the page says which source answered;
      3. nothing is claimed that was not read: refused (401, 403, 404, 429), empty and malformed answers are Not read with a reason, never zero; the two optional reads
         (directory/subscriptions and the environments of a billing policy) degrade the same way, use the hosts and sign-ins already in use and are not retried on a server error;
         -SkipEntra, -SkipM365Copilot, -SkipUsage and -AuthMethod Token are honored;
      4. the page adds no finding and changes no score, no existing KPI and no existing file; its only KPI keys are new ones;
      5. hostile text (script tags, event handlers, entities, quotes, formulas, control characters, emoji, very long values) is encoded or neutralized in report.html, the CSV files,
         report.docx and report.pptx;
      6. the HTML page reads without JavaScript (real tables and open details), every in-page link points at an element and nothing links to a tenant address;
      7. -Redact leaves no real name or ID in any file and the post-write redaction check passes;
      8. the numbers agree across the page, the CSV files, the Word report, the PowerPoint deck and run-summary.json, and -Format is honored;
      9. the Summary and the Spend page rate the highest capacity use with one rule (the state of every case agrees in the key numbers, the Word key numbers and the page), and a use that
         was not read is not 0 percent: the KPI is absent and the Summary says Not read with the reason; a capacity type with markup in its name that needs action is named as text;
     10. one number reads the same in the page, capacity.csv, the Word report and the deck (30 MB is 0.03 GB everywhere, and a size above zero is never printed as zero);
     11. every table of the Spend functions that shows part of its rows says Showing N of M and names the CSV file with the rest, in the page, Word and the deck (a wide tenant),
         and the syntax tree lists every Select-Object -First of those functions, so a new cut needs a note;
     12. a count of one is written in the singular (a tenant with one of everything, swept for a one followed by a plural noun);
     13. a large tenant (thousands of environments, tens of thousands of entitlement rows and of credit report rows) is read, built and written in a reasonable time and size.
    It exits with code 1 when anything is wrong. It runs in CI.

.PARAMETER Full
    Builds the large tenant at its full size (5,000 environments, 125,000 entitlement rows, 200,000 credit report rows). Without it the large tenant is a fifth of that, which keeps CI fast.

.PARAMETER KeepReportPath
    Folder to write the reports to (and keep) so you can open them in a browser. Without it the files are written to a temporary folder and deleted.

.EXAMPLE
    .\tools\Test-SpendPage.ps1
#>
[CmdletBinding()]
param([string]$ScriptPath, [string]$KeepReportPath, [switch]$Full)

$ErrorActionPreference = 'Stop'
# $PSScriptRoot is not set yet while parameter defaults are evaluated on Windows PowerShell 5.1, so defaults are resolved here.
$toolsDir = if ($PSScriptRoot) { $PSScriptRoot } else { Split-Path -Parent $MyInvocation.MyCommand.Path }
if (-not $ScriptPath) { $ScriptPath = Join-Path (Split-Path -Parent $toolsDir) 'Invoke-PPCSReview.ps1' }

$env:PPCS_DOTSOURCE = '1'
. $ScriptPath
$script:Auth.TenantGuid = '00000000-0000-0000-0000-000000000000'
Add-Type -AssemblyName System.IO.Compression
Add-Type -AssemblyName System.IO.Compression.FileSystem
Add-Type -AssemblyName System.Net.Http

$failures = New-Object System.Collections.Generic.List[string]
$checks = 0
function Assert-That {
    param([bool]$Condition, [string]$Message)
    $script:checks++
    if (-not $Condition) { $script:failures.Add($Message) }
}

# ---- the network: the first route whose pattern matches the address answers (later routes win); an answer is a hashtable with Body, Status, Headers, Bytes or ErrorDetails.
# The last answer of a route repeats. Everything else answers with an empty list.
if (-not ('SpendFailException' -as [type])) {
    Add-Type -TypeDefinition @'
public class SpendFailException : System.Exception {
    public object Response;
    public SpendFailException(string message, object response) : base(message) { Response = response; }
}
'@
}
$script:Routes = New-Object System.Collections.ArrayList
$script:Calls = New-Object System.Collections.ArrayList
function Get-AccessTokenFor { param([string]$Resource) 'fake-token' }
function Start-Sleep { param([int]$Seconds, [int]$Milliseconds) }
function Set-Route {
    param([string]$Match, $Answers, [string]$Method = '')
    $script:Routes.Insert(0, [pscustomobject]@{ Match = $Match; Method = $Method; Answers = @($Answers); Next = 0 })
}
function Invoke-WebRequest {
    [CmdletBinding()]
    param([string]$Uri, [string]$Method = 'GET', $Headers, [switch]$UseBasicParsing, $Body, $ContentType, [int]$TimeoutSec)
    [void]$script:Calls.Add([pscustomobject]@{ Uri = $Uri; Method = $Method; Authorization = [string]$Headers['Authorization']; Body = $Body })
    foreach ($r in $script:Routes) {
        if ($Uri -notmatch $r.Match) { continue }
        if ($r.Method -and $r.Method -ne $Method) { continue }
        $i = [Math]::Min($r.Next, $r.Answers.Count - 1)
        $r.Next++
        $x = $r.Answers[$i]
        $status = if ($x.ContainsKey('Status')) { [int]$x.Status } else { 200 }
        if ($status -ge 400) {
            $resp = New-Object System.Net.Http.HttpResponseMessage([System.Enum]::ToObject([System.Net.HttpStatusCode], $status))
            if ($x.Headers) { foreach ($k in $x.Headers.Keys) { [void]$resp.Headers.TryAddWithoutValidation($k, [string]$x.Headers[$k]) } }
            $er = New-Object System.Management.Automation.ErrorRecord((New-Object SpendFailException("Response status code does not indicate success: $status ($($x.Reason)).", $resp)), 'WebCmdletWebResponseException', [System.Management.Automation.ErrorCategory]::InvalidOperation, $null)
            if ($x.ContainsKey('ErrorDetails')) { $er.ErrorDetails = New-Object System.Management.Automation.ErrorDetails([string]$x.ErrorDetails) }
            $PSCmdlet.ThrowTerminatingError($er)
        }
        $content = ''
        if ($x.ContainsKey('Bytes')) { $content = $x.Bytes }
        elseif ($x.Body -is [string]) { $content = $x.Body }
        elseif ($null -ne $x.Body) { $content = $x.Body | ConvertTo-Json -Depth 20 -Compress }
        return [pscustomobject]@{ StatusCode = $status; Content = $content; Headers = $x.Headers }
    }
    [pscustomobject]@{ StatusCode = 200; Content = '{"value":[]}'; Headers = $null }
}
function Get-CallCount { param([string]$Match, [string]$Method = '') @($script:Calls | Where-Object { $_.Uri -match $Match -and (-not $Method -or $_.Method -eq $Method) }).Count }
function ConvertTo-GzipBytes {
    param([string]$Text, [switch]$Bom)
    $ms = New-Object System.IO.MemoryStream
    $gz = New-Object System.IO.Compression.GZipStream($ms, [System.IO.Compression.CompressionMode]::Compress)
    $bytes = [System.Text.Encoding]::UTF8.GetBytes($(if ($Bom) { [string][char]0xFEFF + $Text } else { $Text }))
    $gz.Write($bytes, 0, $bytes.Length); $gz.Dispose()
    return , $ms.ToArray()
}

# ---- a made-up tenant. Names can be replaced (hostile text) and ids stay the same.
$pp = "https://$PowerPlatformApiHost"
function New-TestEnv {
    param([int]$N, [string]$Name, [string]$Type, [bool]$Dataverse = $true)
    [pscustomobject]@{
        Id = ('e0000000-0000-4000-8000-{0:D12}' -f $N); Name = $Name; Type = $Type; IsManaged = $true; GroupId = ''; Group = ''; CreatedById = ''; CreatedAt = '2025-01-01'
        Url = $(if ($Dataverse) { "https://org$N.crm.dynamics.com" } else { '' }); DataverseId = $(if ($Dataverse) { "dv-$N" } else { '' }); SecurityGroupId = ''
        Apps = 1; Flows = 1; Agents = 1; Sites = 0; Retention = 'P7D'; State = 'Ready'; Geo = 'US'; Location = 'unitedstates'
    }
}
function Get-TestEnvMap {
    param([hashtable]$Name = @{})
    $n = @{ Prod = 'Contoso Production'; Default = 'Personal Productivity'; Sandbox = 'Contoso Sandbox'; Dev = 'Contoso Dev'; Finance = 'Contoso Finance Prod'; Trial = 'Contoso Trial' }
    foreach ($k in $Name.Keys) { $n[$k] = $Name[$k] }
    $m = @{}
    foreach ($e in @((New-TestEnv 1 $n.Prod 'Production'), (New-TestEnv 2 $n.Default 'Default'), (New-TestEnv 3 $n.Sandbox 'Sandbox'), (New-TestEnv 4 $n.Dev 'Developer'), (New-TestEnv 5 $n.Finance 'Production'),
            (New-TestEnv 6 $n.Trial 'Trial'), (New-TestEnv 7 'Teams environment' 'Teams' $false))) { $m[$e.Id] = $e }
    return $m
}
function Get-TestCreditRow {
    param([hashtable]$Name = @{})
    $n = @{ Product = 'Copilot Studio'; Chat = 'Microsoft 365 Copilot Chat'; Feature = 'Generative answers'; Feature2 = 'Classic answers'; Feature3 = 'Agent flow actions'; Channel = 'Teams'; Model = 'GPT-4.1'; ReportEnv = 'Orphan environment' }
    foreach ($k in $Name.Keys) { $n[$k] = $Name[$k] }
    return @(
        @{ EnvironmentID = 'e0000000-0000-4000-8000-000000000001'; EnvironmentName = 'Contoso Production'; EnvironmentType = 'Production'; ResourceID = 'c0000000-0000-4000-8000-000000000001'; ResourceName = 'Billing bot'; ResourceType = 'Agent'; Product = $n.Product; Feature = $n.Feature; Channel = $n.Channel; LLMModel = $n.Model; BilledCredits = 12000.5; NonBilledCredits = 0 }
        @{ EnvironmentID = 'e0000000-0000-4000-8000-000000000001'; EnvironmentName = 'Contoso Production'; EnvironmentType = 'Production'; ResourceID = 'c0000000-0000-4000-8000-000000000001'; ResourceName = 'Billing bot'; ResourceType = 'Agent'; Product = $n.Product; Feature = $n.Feature2; Channel = $n.Channel; LLMModel = ''; BilledCredits = 800; NonBilledCredits = 200 }
        @{ EnvironmentID = 'e0000000-0000-4000-8000-000000000003'; EnvironmentName = 'Contoso Sandbox'; EnvironmentType = 'Sandbox'; ResourceID = 'c0000000-0000-4000-8000-000000000002'; ResourceName = 'HR bot'; ResourceType = 'Agent'; Product = $n.Product; Feature = $n.Feature; Channel = 'Web'; LLMModel = $n.Model; BilledCredits = 3000; NonBilledCredits = 1500 }
        @{ EnvironmentID = 'e0000000-0000-4000-8000-000000000002'; EnvironmentName = 'Personal Productivity'; EnvironmentType = 'Default'; ResourceID = 'c0000000-0000-4000-8000-000000000003'; ResourceName = 'Chat'; ResourceType = 'Agent'; Product = $n.Chat; Feature = $n.Feature3; Channel = 'Microsoft 365 Copilot'; LLMModel = 'GPT-4o'; BilledCredits = 0; NonBilledCredits = 4000 }
        @{ EnvironmentID = 'e0000000-0000-4000-8000-0000000000f9'; EnvironmentName = $n.ReportEnv; EnvironmentType = 'Sandbox'; ResourceID = ''; ResourceName = ''; ResourceType = ''; Product = $n.Product; Feature = 'Unattributed'; Channel = ''; LLMModel = ''; BilledCredits = 100; NonBilledCredits = 25 }
    )
}
# The totals of Get-TestCreditRow: billed 15,900.5, not billed 5,725, so 21,625.5 credits and 21,626 on the page (whole credits, the parts add up: 15,901 billed and 5,725 not billed).

function Set-Network {
    param([hashtable]$Name = @{}, [string]$Credits = 'report')
    $script:Routes.Clear(); $script:Calls.Clear()
    $nm = @{ Billing = 'Contoso PAYG'; Sku = 'POWERAPPS_PER_USER'; Spend = 'Everyone Cowork' }
    foreach ($k in $Name.Keys) { $nm[$k] = $Name[$k] }
    Set-Route 'licensing/tenantCapacity' @(@{ Body = @{
                tenantId = '5d2f7a1c-3b84-4e6d-9a10-c47e8b2f6d35'; licenseModelType = 'StorageDriven'; capacitySummary = @{ status = 'AvailableByOverflow'; statusMessage = 'Log capacity is over its entitlement and covered by database capacity.'; statusMessageCode = 'LogOverDBCover' }
                temporaryLicenseInfo = @{ hasTemporaryLicense = $false }
                tenantCapacities = @(
                    @{ capacityType = 'Database'; capacityUnits = 'MB'; totalCapacity = 1126400; consumption = @{ actual = 1262000 }; status = 'NotAvailable'; capacityEntitlements = @(@{ capacitySubType = 'DatabaseBase'; capacityType = 'Database'; totalCapacity = 10240 }, @{ capacitySubType = 'DatabaseIncremental'; capacityType = 'Database'; totalCapacity = 1000000; maxNextLifecycleDate = '2027-03-01T00:00:00Z' }, @{ capacitySubType = 'DatabaseAddOn'; capacityType = 'Database'; totalCapacity = 116160; maxNextLifecycleDate = '2027-06-30T00:00:00Z' }) }
                    @{ capacityType = 'File'; capacityUnits = 'MB'; totalCapacity = 4300800; consumption = @{ actual = 1228800 }; status = 'Available' }
                    @{ capacityType = 'Log'; capacityUnits = 'MB'; totalCapacity = 51200; consumption = @{ actual = 61440 }; status = 'AvailableByOverflow' }
                    @{ capacityType = 'TrialDatabase'; capacityUnits = 'MB'; totalCapacity = 0; consumption = @{ actual = 2048 }; status = 'Available' }
                    @{ capacityType = 'M365EnvironmentCount'; capacityUnits = 'Unit'; totalCapacity = 10; consumption = @{ actual = 4 }; status = 'Available' }
                )
            } })
    Set-Route 'licensing/storageWarning' @(@{ Body = @{ value = @() } })
    Set-Route 'licensing/billingPolicies\?' @(@{ Body = @{ value = @(
                    @{ id = 'b1111111-1111-4111-8111-000000000001'; name = $nm.Billing; status = 'Enabled'; location = 'unitedstates'; lastModifiedOn = '2026-11-20T10:00:00Z'; billingInstrument = @{ subscriptionId = 'a2222222-2222-4222-8222-000000000009'; resourceGroup = 'rg-copilot' } }
                    @{ id = 'b1111111-1111-4111-8111-000000000002'; name = 'Old policy'; status = 'Disabled'; location = 'unitedstates'; lastModifiedOn = '2025-05-01T10:00:00Z'; billingInstrument = @{ subscriptionId = 'a2222222-2222-4222-8222-000000000008'; resourceGroup = 'rg-old' } }) } })
    Set-Route 'billingPolicies/b1111111-1111-4111-8111-000000000001/environments' @(@{ Body = @{ value = @(@{ billingPolicyId = 'b1111111-1111-4111-8111-000000000001'; environmentId = 'E0000000-0000-4000-8000-000000000001' }, @{ billingPolicyId = 'b1111111-1111-4111-8111-000000000001'; environmentId = 'e0000000-0000-4000-8000-000000000003' }) } })
    Set-Route 'billingPolicies/b1111111-1111-4111-8111-000000000002/environments' @(@{ Body = @{ value = @() } })
    $ent = {
        param($n, $alloc, $used, $status, $pool, $payg, $clean)
        @(
            @{ entitlementId = 'MCSMessages'; environmentId = ('e0000000-0000-4000-8000-{0:D12}' -f $n); cleanupOpportunitySize = $clean; recommendationCount = 2; addons = @(@{ addonType = 'AI'; allocated = 500; addonUnit = 'Count' })
                entitlement = @{ unit = 'Count'; capacity = @{ allocated = @{ value = $alloc }; consumed = @{ value = $used; consumptionType = 'MonthToDate' }; availableQuantity = [math]::Max(0, $alloc - $used); status = $status; enforcementRules = @(@{ ruleType = 'PayGo'; enabled = $payg }, @{ ruleType = 'TenantPool'; enabled = $pool }) }; payGo = @{ consumed = @{ value = $(if ($payg) { 120 } else { 0 }) } } } }
            @{ entitlementId = 'AI'; environmentId = ('e0000000-0000-4000-8000-{0:D12}' -f $n); cleanupOpportunitySize = $clean; entitlement = @{ unit = 'Count'; capacity = @{ allocated = @{ value = 500 }; consumed = @{ value = 120 }; status = 'WithinCapacity' } } }
        )
    }
    Set-Route 'environments/e0000000-0000-4000-8000-000000000001/entitlements' @(@{ Body = (& $ent 1 5000 6200 'Overage' $false $true 5368709120) })
    Set-Route 'environments/e0000000-0000-4000-8000-000000000002/entitlements' @(@{ Body = (& $ent 2 0 300 'WithinCapacity' $true $false 0) })
    Set-Route 'environments/e0000000-0000-4000-8000-000000000003/entitlements' @(@{ Body = (& $ent 3 2000 2100 'CoveredOverage' $false $true 1073741824) })
    Set-Route 'environments/e0000000-0000-4000-8000-000000000004/entitlements' @(@{ Body = (& $ent 4 0 50 'WithinCapacity' $true $false 0) })
    Set-Route 'environments/e0000000-0000-4000-8000-000000000005/entitlements' @(@{ Status = 403; Reason = 'Forbidden' })
    Set-Route 'environments/e0000000-0000-4000-8000-000000000006/entitlements' @(@{ Body = @() })
    if ($Credits -eq 'insight') {
        Set-Route 'licensing/entitlements/MCSMessages/resources' @(@{ Body = @{ value = @(
                        @{ resourceId = 'c0000000-0000-4000-8000-000000000001'; environmentId = 'e0000000-0000-4000-8000-000000000001'; unit = 'Credits'; consumed = 12800; metadata = @{ Feature = 'Generative answers'; ProductName = 'Copilot Studio' } }
                        @{ resourceId = 'c0000000-0000-4000-8000-000000000002'; environmentId = 'e0000000-0000-4000-8000-000000000003'; unit = 'Credits'; consumed = 4500; metadata = @{ Feature = 'Generative answers'; ProductName = 'Copilot Studio' } }) } })
    }
    else {
        Set-Route 'licensing/entitlements/MCSMessages/resources' @(@{ Status = 403; Reason = 'Forbidden' })
        $opUrl = "$pp/copilotstudio/licensing/reports/FeatureDetailsPerResource/operations/11111111-2222-3333-4444-555555555555?api-version=$ApiVersion"
        $fileUrl = "$pp/copilotstudio/licensing/reports/FeatureDetailsPerResource/files/FeatureDetailsPerResource_tenant_2026-11-13_2026-12-11_Summary.json.gz?api-version=$ApiVersion"
        Set-Route 'copilotstudio/licensing/reports/FeatureDetailsPerResource\?' @(@{ Status = 202; Headers = @{ Location = $opUrl; 'Retry-After' = '5' } }) 'POST'
        Set-Route '/operations/' @(@{ Body = @{ status = 'Succeeded'; fileName = 'FeatureDetailsPerResource_tenant_2026-11-13_2026-12-11_Summary.json.gz' }; Headers = @{ Location = $fileUrl } })
        Set-Route '/files/' @(@{ Bytes = (ConvertTo-GzipBytes ((Get-TestCreditRow $Name) | ConvertTo-Json -Depth 5 -Compress) -Bom) })
    }
    Set-Route 'v1.0/subscribedSkus' @(@{ Body = @{ value = @(
                    @{ skuId = 'F1111111-0000-4000-8000-000000000001'; skuPartNumber = 'Microsoft_365_Copilot'; capabilityStatus = 'Enabled'; appliesTo = 'User'; prepaidUnits = @{ enabled = 500; suspended = 0; warning = 0 }; consumedUnits = 420; servicePlans = @(@{ servicePlanName = 'M365_COPILOT_APPS' }, @{ servicePlanName = 'M365_COPILOT_TEAMS' }) }
                    @{ skuId = 'f1111111-0000-4000-8000-000000000002'; skuPartNumber = $nm.Sku; capabilityStatus = 'Enabled'; appliesTo = 'User'; prepaidUnits = @{ enabled = 200; suspended = 0; warning = 0 }; consumedUnits = 90; servicePlans = @() }
                    @{ skuId = 'f1111111-0000-4000-8000-000000000003'; skuPartNumber = 'FLOW_FREE'; capabilityStatus = 'Enabled'; appliesTo = 'User'; prepaidUnits = @{ enabled = 10000; suspended = 0; warning = 0 }; consumedUnits = 340; servicePlans = @() }
                    @{ skuId = 'f1111111-0000-4000-8000-000000000004'; skuPartNumber = 'SPE_E5'; capabilityStatus = 'Enabled'; appliesTo = 'User'; prepaidUnits = @{ enabled = 1000; suspended = 0; warning = 0 }; consumedUnits = 980; servicePlans = @() }
                    @{ skuId = 'f1111111-0000-4000-8000-000000000005'; skuPartNumber = 'POWER_BI_PRO'; capabilityStatus = 'Warning'; appliesTo = 'User'; prepaidUnits = @{ enabled = 50; suspended = 0; warning = 50 }; consumedUnits = 12; servicePlans = @() }) } })
    Set-Route 'v1.0/directory/subscriptions' @(@{ Body = @{ value = @(
                    @{ id = 's1'; skuId = 'f1111111-0000-4000-8000-000000000001'; skuPartNumber = 'Microsoft_365_Copilot'; status = 'Enabled'; isTrial = $false; nextLifecycleDateTime = '2027-02-01T00:00:00Z'; totalLicenses = 500 }
                    @{ id = 's2'; skuId = 'f1111111-0000-4000-8000-000000000002'; skuPartNumber = $nm.Sku; status = 'Enabled'; isTrial = $true; nextLifecycleDateTime = ((Get-Date).ToUniversalTime().AddDays(12).ToString('yyyy-MM-dd') + 'T00:00:00Z'); totalLicenses = 200 }
                    @{ id = 's3'; skuId = 'f1111111-0000-4000-8000-000000000005'; skuPartNumber = 'POWER_BI_PRO'; status = 'Warning'; isTrial = $false; nextLifecycleDateTime = '2026-12-30T00:00:00Z'; totalLicenses = 50 }) } })
    Set-Route 'beta/copilot/costManagement/spendingPolicies$' @(@{ Body = @{ value = @(
                    @{ id = 'p1'; displayName = $nm.Spend; status = 'enabled'; '@odata.type' = '#microsoft.graph.allUsersSpendingPolicy'; billingMethods = 'prepaidCredits,payAsYouGo'; periodLimit = @{ '@odata.type' = '#microsoft.graph.copilotUnlimitedQuantity' }; perUserLimit = @{ '@odata.type' = '#microsoft.graph.copilotLimitedQuantity'; value = 500 }; lastModifiedDateTime = '2026-11-02T08:00:00Z' }
                    @{ id = 'p2'; displayName = 'Finance pilot'; status = 'enabled'; '@odata.type' = '#microsoft.graph.selectedGroupsSpendingPolicy'; billingMethods = 'prepaidCredits'; periodLimit = @{ '@odata.type' = '#microsoft.graph.copilotLimitedQuantity'; value = 20000 }; perUserLimit = @{ '@odata.type' = '#microsoft.graph.copilotUnlimitedQuantity' }; lastModifiedDateTime = '2026-10-02T08:00:00Z' }
                    @{ id = 'p3'; displayName = 'Retired'; status = 'disabled'; '@odata.type' = '#microsoft.graph.allUsersSpendingPolicy'; billingMethods = 'payAsYouGo'; periodLimit = @{ '@odata.type' = '#microsoft.graph.copilotLimitedQuantity'; value = 100 }; perUserLimit = @{ '@odata.type' = '#microsoft.graph.copilotUnlimitedQuantity' }; lastModifiedDateTime = '2026-01-02T08:00:00Z' }) } })
    Set-Route 'spendingPolicies/p1/serviceSettings' @(@{ Body = @{ value = @(@{ serviceId = 'cowork'; state = 'enabled' }, @{ serviceId = 'copilotStudio'; state = 'enabled' }) } })
    Set-Route 'spendingPolicies/p2/serviceSettings' @(@{ Body = @{ value = @(@{ serviceId = 'copilotStudio'; state = 'enabled' }, @{ serviceId = 'cowork'; state = 'disabled' }) } })
    Set-Route 'assignedGroups' @(@{ Body = @{ value = @(@{ id = 'g1'; displayName = 'Finance Copilot pilot' }) } })
    Set-Route 'spendingPolicies/p1/emailThresholdSettings' @(@{ Body = @{ isEnabled = $true; thresholds = @(@{ percentage = 80 }) } })
    Set-Route 'spendingPolicies/p2/emailThresholdSettings' @(@{ Status = 404; Reason = 'Not Found'; ErrorDetails = '{"error":{"code":"itemNotFound","message":"No alert."}}' })
    Set-Route 'getTenantCreditBalance' @(@{ Body = @{ billingMethodBalances = @(
                    @{ billingMethod = 'prepaidCredits'; purchasedQuantity = 100000; consumedQuantity = 61250.5; remainingQuantity = 38749.5; unit = 'copilotCredit'; dataStatus = @{ lastModifiedDateTime = '2026-12-12T01:00:00Z' } }
                    @{ billingMethod = 'payAsYouGo'; consumedQuantity = 1200; unit = 'copilotCredit'; dataStatus = @{ lastModifiedDateTime = '2026-12-12T01:00:00Z' } }) } })
}

# ---- run the collection steps the page reads from, in the order the script runs them (with the same gates)
$script:TestInv = [pscustomobject]@{ Flows = [pscustomobject]@{ Ok = $true; Data = @() }; Apps = [pscustomobject]@{ Ok = $true; Data = @() } }
$script:TestAgents = @([pscustomobject]@{ Id = 'c0000000-0000-4000-8000-000000000001'; Agent = 'Billing bot'; Environment = 'Contoso Production'; Owner = ''; Channels = ''; LastPublished = '2026-11-01'; Auth = 'Entra' })
$FlowRunSampleLimit = 0
function Initialize-Scenario {
    param([hashtable]$Name = @{}, [string]$Credits = 'report')
    $script:Findings.Clear(); $script:Limitations.Clear(); $script:ApiLog.Clear(); $script:Kpi.Clear(); $script:Usage.Clear()
    $script:EnvMap = Get-TestEnvMap $Name
    $script:RunCreditReport = $true
    $script:StepConfidence = ''
    Initialize-SpendState
    Set-Network -Name $Name -Credits $Credits
}
function Invoke-Collect {
    param([switch]$NoUsage)
    $script:RunM365Copilot = (-not $SkipEntra) -and (-not $SkipM365Copilot) -and $AuthMethod -ne 'Token'
    $script:StepErrors = New-Object System.Collections.Generic.List[string]
    # Each step runs like the script runs it: an error in one step is kept and the next step still runs. The progress lines of the steps are not shown.
    $steps = New-Object System.Collections.ArrayList
    [void]$steps.Add({ Test-Capacity })
    if (-not $NoUsage) { [void]$steps.Add({ Test-Usage -Inv $script:TestInv -EnvMap $script:EnvMap -AgentView $script:TestAgents }) }
    [void]$steps.Add({ Test-CreditControls -EnvMap $script:EnvMap })
    if ($script:RunM365Copilot) { [void]$steps.Add({ Test-CopilotLicense }); [void]$steps.Add({ Test-CopilotSpendingPolicy }) }
    foreach ($s in $steps) {
        try { $null = & $s 6>$null } catch { [void]$script:StepErrors.Add($_.Exception.Message) }
    }
}
function Get-FindingBy { param([string]$Id, [string]$Title) @($script:Findings | Where-Object { $_.Id -eq $Id -and $_.Title -like $Title })[0] }
function Get-Reason { param($Section) (@($Section.Reason, $Section.Next) | Where-Object { $_ }) -join ' ' }

# ---- 1: a full tenant, credits read through the Copilot Credit usage report
Initialize-Scenario
Invoke-Collect
Assert-That ($script:StepErrors.Count -eq 0) "No collection step should fail on a normal tenant (found: $($script:StepErrors -join ' | '))."
$findingCount = $script:Findings.Count
$kpiBefore = @($script:Kpi.Keys)
$m = Get-SpendModel
Assert-That ($null -ne $m) 'The model should exist when the steps read data.'
Assert-That ($script:Findings.Count -eq $findingCount) 'Building the model must not add a finding.'
$newKpi = @($script:Kpi.Keys | Where-Object { $kpiBefore -notcontains $_ } | Sort-Object)
Assert-That (($newKpi -join '|') -eq 'Capacity over entitlement (types)|Credits consumed (window)') "The model should add exactly two new KPI keys (found: $($newKpi -join ', '))."
$bad = @($script:Calls | Where-Object { $_.Uri -notmatch '^https://(api\.powerplatform\.com|graph\.microsoft\.com)/' })
Assert-That ($bad.Count -eq 0) 'Only the Power Platform API host and Microsoft Graph should be called.'
Assert-That (@($script:Calls | Where-Object { $_.Authorization -ne 'Bearer fake-token' }).Count -eq 0) 'Every call should use the sign-in already in use.'
Assert-That (@($script:Calls | Where-Object { $_.Method -ne 'GET' }).Count -eq 1 -and (Get-CallCount 'FeatureDetailsPerResource\?' 'POST') -eq 1) 'Only the documented report request is not a GET.'
Assert-That ((Get-CallCount 'v1\.0/directory/subscriptions') -eq 1 -and (Get-CallCount 'billingPolicies/[^/]+/environments') -eq 2) 'The two optional reads should be made once each (one for each billing policy).'
# capacity
$cap = $m.Capacity
Assert-That ($cap.State -eq 'Read' -and @($cap.Row).Count -eq 5) "Five capacity types expected (found $(@($cap.Row).Count))."
$byType = @{}; foreach ($r in $cap.Row) { $byType[$r.Type] = $r }
Assert-That ($byType.Database.Units -eq 'MB' -and $byType.Database.Total -eq 1126400 -and $byType.Database.Used -eq 1262000 -and $byType.Database.Percent -eq 112 -and $byType.Database.Over -eq 135600 -and $byType.Database.State -eq 'Needs action') 'Database is 112 percent used, over its total and not covered: needs action.'
Assert-That ($byType.Log.Percent -eq 120 -and $byType.Log.Over -eq 10240 -and $byType.Log.State -eq 'Watch' -and $byType.Log.ServiceStatus -eq 'AvailableByOverflow') 'Log is over its own total but the service says it is available by overflow: watch, not needs action.'
Assert-That ($byType.File.Percent -eq 28.6 -and $byType.File.State -eq 'OK' -and $byType.File.Over -eq 0) 'File is within its total.'
Assert-That ($null -eq $byType.TrialDatabase.Percent -and $null -eq $byType.TrialDatabase.Over -and $byType.TrialDatabase.State -eq 'No rule') 'A type with a total of zero has no share and no over-by, and no rule judges it.'
Assert-That ($cap.Over -eq 2 -and $cap.Needs -eq 1 -and $cap.Covered -eq 1 -and $cap.Worst.Type -eq 'Log' -and $cap.Worst.Percent -eq 120) 'Two types are above their own total (one covered), one needs action, and the highest use is Log at 120 percent.'
Assert-That (@($cap.Source).Count -eq 3 -and @($cap.Source | Where-Object { $_.Source -eq 'Add-on' }).Count -eq 1) 'The three parts of the database total should be kept.'
Assert-That ($script:Kpi['Capacity over entitlement (types)'] -eq 2) 'The KPI should count the types above their own total.'
$f153 = Get-FindingBy '15.3' 'Dataverse capacity*'
Assert-That ($f153.Value -match 'capacity: ([\d.]+)%' -and [double]$Matches[1] -eq $cap.Worst.Percent -and $script:Kpi['Highest Dataverse capacity use %'] -eq $cap.Worst.Percent) 'The highest storage use should be the same figure as finding 15.3 and its KPI.'
# entitlements
$ent = $m.Entitlement
Assert-That ($ent.State -eq 'Read' -and $ent.Read -eq 5 -and $ent.Failed -eq 1 -and $ent.Total -eq 6 -and $ent.Scanned -eq 6 -and -not $ent.Cut) 'Entitlements were read for 5 of 6 Dataverse environments, one refused.'
Assert-That (@($ent.Credit).Count -eq 4 -and @($ent.Over).Count -eq 2 -and $ent.OverOnly -eq 1 -and $ent.Covered -eq 1 -and @($ent.Pool).Count -eq 2 -and @($ent.PayGo).Count -eq 2 -and @($ent.Unbounded).Count -eq 2) 'Four environments have a credit entitlement: 2 in overage (1 covered), 2 on the tenant pool, 2 pay-as-you-go, 2 on the pool with no allocation.'
$f152 = Get-FindingBy '15.2' 'Copilot credit boundaries by environment'
$pat = '^(\d+) environments with a credit entitlement: drawing from tenant pool (\d+); pay-as-you-go (\d+); in overage (\d+); non-production drawing from the pool with no allocation (\d+)$'
Assert-That ($f152.Value -match $pat -and [int]$Matches[1] -eq @($ent.Credit).Count -and [int]$Matches[2] -eq @($ent.Pool).Count -and [int]$Matches[3] -eq @($ent.PayGo).Count -and [int]$Matches[4] -eq @($ent.Over).Count -and [int]$Matches[5] -eq @($ent.Unbounded).Count) 'The environment counts should be the same numbers as finding 15.2.'
Assert-That (@($ent.Row).Count -eq 8 -and @($ent.Other).Count -eq 1 -and $ent.Other[0].EntitlementId -eq 'AI' -and $ent.Other[0].Environments -eq 4) 'Every entitlement row should be kept, not only the Copilot credit rows (AI credits in 4 environments).'
Assert-That ($ent.CleanupBytes -eq 6442450944 -and $ent.CleanupEnvironments -eq 2) 'Reclaimable storage should be 6 GiB in 2 environments.'
# credits
$c = $m.Credits
Assert-That ($c.State -eq 'Read' -and $c.Source -eq 'report' -and $c.Split -and $c.Rows -eq 5 -and $c.Total -eq 21626 -and $c.Billed -eq 15901 -and $c.NotBilled -eq 5725 -and ($c.Billed + $c.NotBilled) -eq $c.Total) 'Credits: 21,626 in all, 15,901 billed and 5,725 not billed (whole credits that add up).'
Assert-That ($script:Kpi['Credits consumed (window)'] -eq 21626) 'The credit KPI should be the total on the page.'
Assert-That ($c.UnattributedRows -eq 1 -and $c.Unattributed -eq 125) 'Credits on rows with no resource ID should be counted apart.'
foreach ($dimName in $c.Dimension.Keys) { foreach ($r in $c.Dimension[$dimName]) { Assert-That (($r.Billed + $r.NotBilled) -eq $r.Credits) "Dimension $dimName, $($r.Name): billed plus not billed should be the credits." } }
$envRows = @($c.Dimension['Environment'])
Assert-That ($envRows.Count -eq 4 -and $envRows[0].Name -eq 'Contoso Production' -and $envRows[0].Credits -eq 13000 -and @($envRows | Where-Object Name -eq 'Orphan environment').Count -eq 1) 'Credits by environment: the environment list names the environments and keeps one that is not in the environment list of the run.'
Assert-That (@($c.Dimension['Product']).Count -eq 2 -and @($c.Dimension['Feature']).Count -eq 4 -and @($c.Dimension['Channel']).Count -eq 4 -and @($c.Dimension['Model']).Count -eq 3 -and @($c.Dimension['Resource type']).Count -eq 2) 'All six breakdowns should be kept.'
# licenses
$l = $m.Licenses
Assert-That ($l.State -eq 'Read' -and @($l.Row).Count -eq 5 -and $l.Copilot.Known -and $l.Copilot.Skus -eq 1 -and $l.Copilot.Purchased -eq 500 -and $l.Copilot.Assigned -eq 420 -and $l.Copilot.NotAssigned -eq 80) 'Every license SKU should be kept; the Microsoft 365 Copilot seats are 420 of 500, 80 not assigned.'
$f189 = @($script:Findings | Where-Object { $_.Id -eq '18.9' -and $_.Value -match 'include Microsoft 365 Copilot' })[0]
Assert-That ($f189.Value -match '(\d+) purchased, (\d+) assigned, (\d+) not assigned' -and [int]$Matches[1] -eq 500 -and [int]$Matches[2] -eq 420 -and [int]$Matches[3] -eq 80) 'The seat numbers should be the same as finding 18.9.'
$sku = @{}; foreach ($r in $l.Row) { $sku[$r.Sku] = $r }
Assert-That ($sku['Microsoft_365_Copilot'].Area -eq 'Microsoft 365 Copilot' -and $sku['POWERAPPS_PER_USER'].Area -eq 'Power Platform and Copilot Studio' -and $sku['SPE_E5'].Area -eq 'Other') 'SKUs should be grouped by area.'
Assert-That ($l.SubscriptionState -eq 'Read' -and $sku['POWERAPPS_PER_USER'].Trial -eq 'Yes' -and $sku['Microsoft_365_Copilot'].Trial -eq 'No' -and $sku['SPE_E5'].Trial -eq '' -and $null -eq $sku['SPE_E5'].NextChange -and $l.TrialsEnding -eq 1) 'The subscription read should add the trial flag and next change, and a SKU with no subscription stays empty (Not read).'
Assert-That ($sku['FLOW_FREE'].NotAssigned -eq 9660 -and $sku['FLOW_FREE'].PercentAssigned -eq 3) 'Not assigned seats and the share assigned should be worked out for every SKU.'
# billing and policies
$b = $m.Billing
Assert-That ($b.State -eq 'Read' -and @($b.Row).Count -eq 2 -and $b.Enabled -eq 1 -and $b.Disabled -eq 1 -and $b.LinkState -eq 'Read' -and $b.LinkRead -eq 2 -and $b.PayGoEnvironment -eq 2 -and @($b.Link).Count -eq 2) 'Two billing policies, 2 environments linked to the enabled one.'
Assert-That (@($b.Link | Where-Object { $_.Environment -eq 'Contoso Production' -and $_.EnvironmentType -eq 'Production' }).Count -eq 1) 'An environment id in a different case should still be matched to its name.'
$pol = $m.Policies
Assert-That ($pol.State -eq 'Read' -and @($pol.Row).Count -eq 3) 'Three spending policies expected.'
$cowork = @($pol.Row | Where-Object Policy -eq 'Everyone Cowork')[0]
Assert-That ($cowork.Audience -eq 'All users' -and $cowork.MonthlyLimitKind -eq 'Unlimited' -and $cowork.PerUserLimit -eq 500 -and $cowork.Cowork -eq $true -and $cowork.Alerts -match 'On') 'The all-users policy: unlimited, 500 per user, selects Cowork, alert on.'
$retired = @($pol.Row | Where-Object Policy -eq 'Retired')[0]
Assert-That ($null -eq $retired.Cowork -and $retired.ServicesNote -match 'not enabled' -and $retired.Alerts -match 'not enabled') 'A disabled policy is not read for services or alerts, and says so.'
$bal = $m.Balance
Assert-That ($bal.State -eq 'Read' -and @($bal.Row).Count -eq 2 -and $bal.Row[0].BillingMethod -eq 'Prepaid credits' -and $bal.Row[0].Remaining -eq 38749.5 -and $null -eq $bal.Row[1].Purchased) 'The balance has prepaid credits with a remaining figure and pay-as-you-go with no pool.'
# ledger
$rows = @($m.Ledger | ForEach-Object { @($_.Rows) })
Assert-That ($m.Ledger.Count -eq 3 -and $rows.Count -eq 7) 'The ledger should have three groups and seven numbers (the idle Copilot seats are the seventh).'
Assert-That (($rows | ForEach-Object { $_.Value }) -join '|' -eq '120%|2|21,626|420|Not read|2|2') "Ledger values: 120%|2|21,626|420|Not read|2|2 expected (the seat activity step did not run here; found $(($rows | ForEach-Object { $_.Value }) -join '|'))."
Assert-That (($rows | ForEach-Object { $_.State }) -join '|' -eq 'Needs action|Needs action|No rule|No rule||No rule|No rule') "Ledger states (found $(($rows | ForEach-Object { $_.State }) -join '|'))."
Assert-That (@($rows | Where-Object { -not $_.Basis -or -not $_.Definition }).Count -eq 0) 'Every ledger number should have a basis and a definition.'
Assert-That (@($m.Read | Where-Object { $_.State -ne 'Read' }).Count -eq 3 -and @($m.Read | Where-Object { $_.State -eq 'Partly read' -and $_.Source -match 'Entitlements' }).Count -eq 1 -and @($m.Read | Where-Object { $_.State -eq 'Not read' -and $_.Source -match 'usage report|funding class' }).Count -eq 2) 'What the page read: all sources read but the entitlements, which are partly read, and the usage report and funding class reads, which this scenario does not run.'
# nothing about money
$allText = ((ConvertTo-Json -InputObject $m -Depth 8 -Compress)) 
Assert-That ($allText -notmatch '(?i)\$\s?\d|\bUSD\b|\bEUR\b|\bGBP\b|price per|per credit') 'The model should speak of credits and capacity units only, never of money.'

# ---- 2: which route answered the credit question
Initialize-Scenario -Credits insight
Invoke-Collect
$m = Get-SpendModel
$c = $m.Credits
Assert-That ((Get-CallCount 'copilotstudio/licensing/reports') -eq 0) 'The usage report must not be requested when the older entitlement insight answered.'
Assert-That ($c.State -eq 'Read' -and $c.Source -eq 'insight' -and -not $c.Split -and $c.Total -eq 17300 -and $c.Rows -eq 2 -and $null -eq $c.Billed -and $c.SourceName -match 'older') 'Insight route: 17,300 credits, no billed and not billed split, and the source is named.'
Assert-That (@($m.Callouts | Where-Object { $_.Title -eq 'Credits came from the older call.' }).Count -eq 1 -and $c.Route -match 'requested only when this call is refused') 'The page should say that the credits came from the older call and when the report is requested.'
Assert-That (@($m.Ledger[1].Rows)[1].Basis -match 'no billed and not billed split') 'The ledger should say there is no billed and not billed split from this source.'
Assert-That (@($m.Read | Where-Object { $_.Source -eq 'Copilot credit consumption' })[0].Where -match 'older call') 'What the page read should name the older call.'
Assert-That ($m.Credits.Dimension['Channel'].Count -eq 1 -and $m.Credits.Dimension['Channel'][0].Name -eq '(not reported)') 'The older call has no channel or model: that is shown as not reported.'

foreach ($case in @(@{ S = 401; Reason = 'Unauthorized' }, @{ S = 403; Reason = 'Forbidden' }, @{ S = 404; Reason = 'Not Found' })) {
    Initialize-Scenario
    Set-Route 'copilotstudio/licensing/reports/FeatureDetailsPerResource\?' @(@{ Status = $case.S; Reason = $case.Reason; ErrorDetails = '{"error":{"code":"Nope","message":"Not for you."}}' }) 'POST'
    Invoke-Collect
    $m = Get-SpendModel
    $c = $m.Credits
    Assert-That ($c.State -eq 'Not read' -and $null -eq $c.Total -and $c.Reason -match 'Entitlement insight: HTTP 403' -and $c.Reason -match "usage report \(request\): HTTP $($case.S)" -and $c.Next -match 'Power Platform admin center') "Credits: the insight was refused and the report request answered $($case.S): Not read with both reasons and a next step."
    $row = @($m.Ledger[1].Rows)[1]
    Assert-That ($row.Value -eq 'Not read' -and -not $row.State -and $row.Basis -match 'HTTP') "Credits: the ledger should say Not read for $($case.S), never zero."
    Assert-That (-not $script:Kpi.Contains('Credits consumed (window)') -and $null -eq (Get-SpendSummary $m).CreditsConsumed) "Credits: no KPI and a null in the run summary when not read ($($case.S))."
    Assert-That ($m.Capacity.State -eq 'Read' -and $m.Licenses.State -eq 'Read' -and $m.Entitlement.State -eq 'Read') 'The other sections should still be read when credits are not.'
}
Initialize-Scenario
Set-Route 'copilotstudio/licensing/reports/FeatureDetailsPerResource\?' @(@{ Status = 429; Reason = 'Too Many Requests'; Headers = @{ 'Retry-After' = '7' } }) 'POST'
Invoke-Collect
$c = (Get-SpendModel).Credits
Assert-That ($c.State -eq 'Not read' -and $c.Reason -match 'HTTP 429' -and $c.Next -match 'busy' -and (Get-CallCount 'FeatureDetailsPerResource\?' 'POST') -eq 1) 'A throttled report request is Not read, says the service was busy and is not submitted again.'
Initialize-Scenario
Set-Route 'licensing/entitlements/MCSMessages/resources' @(@{ Status = 500; Reason = 'Internal Server Error' })
Invoke-Collect
$c = (Get-SpendModel).Credits
Assert-That ($c.State -eq 'Not read' -and (Get-CallCount 'FeatureDetailsPerResource\?' 'POST') -eq 0 -and $c.Reason -match 'HTTP 500') 'A server error on the entitlement insight does not request the report (only a refusal does).'
Initialize-Scenario
$script:RunCreditReport = $false
Invoke-Collect
$c = (Get-SpendModel).Credits
Assert-That ($c.State -eq 'Not read' -and (Get-CallCount 'copilotstudio/licensing/reports') -eq 0 -and $c.Reason -match 'was not requested \(-SkipCreditReport\)') 'With -SkipCreditReport a refused insight is Not read and the report is not requested.'
Initialize-Scenario
Set-Route '/files/' @(@{ Bytes = (ConvertTo-GzipBytes '[]' -Bom) })
Invoke-Collect
$m = Get-SpendModel
Assert-That ($m.Credits.State -eq 'Read' -and $m.Credits.Rows -eq 0 -and $m.Credits.Total -eq 0 -and $m.Capacity.State -eq 'Read') 'A report with no rows is read as no credits in the window (returned none), and it is not the only thing the page shows.'
Initialize-Scenario
Set-Route '/files/' @(@{ Bytes = (ConvertTo-GzipBytes '[{"EnvironmentID":"x","BilledCredits":"many","NonBilledCredits":1}]' -Bom) })
Invoke-Collect
$c = (Get-SpendModel).Credits
Assert-That ($c.State -eq 'Not read' -and $null -eq $c.Total -and $c.Reason -match 'documented shape') 'A report row with no numeric credits is never read as zero: the report is Not read.'

# ---- 3: nothing is claimed that was not read
# capacity
foreach ($case in @(@{ S = 401; Next = 'refused' }, @{ S = 403; Next = 'refused' }, @{ S = 404; Next = 'does not offer' }, @{ S = 429; Next = 'busy' })) {
    Initialize-Scenario
    Set-Route 'licensing/tenantCapacity' @(@{ Status = $case.S; Reason = 'x'; ErrorDetails = '{"error":{"code":"Nope","message":"Not for you."}}' })
    Invoke-Collect
    $m = Get-SpendModel
    Assert-That ($m.Capacity.State -eq 'Not read' -and $m.Capacity.Reason -match "HTTP $($case.S)" -and $m.Capacity.Next -match $case.Next -and @($m.Capacity.Row).Count -eq 0) "Capacity answered $($case.S): Not read with the reason and the next step."
    Assert-That (@($m.Ledger[0].Rows)[0].Value -eq 'Not read' -and -not $script:Kpi.Contains('Capacity over entitlement (types)') -and $null -eq (Get-SpendSummary $m).CapacityTypes) "Capacity answered $($case.S): the ledger, the KPI and the run summary say Not read, not zero."
    Assert-That ($m.Credits.State -eq 'Read' -and $m.Billing.State -eq 'Read' -and $m.Licenses.State -eq 'Read') 'The other sections should still be read when capacity is not.'
}
Initialize-Scenario
Set-Route 'licensing/tenantCapacity' @(@{ Body = @{ capacitySummary = @{ status = 'Available' } } })
Invoke-Collect
$m = Get-SpendModel
Assert-That ($m.Capacity.State -eq 'Not read' -and $m.Capacity.Reason -match 'documented shape' -and $null -eq $m.Capacity.Worst) 'An answer with no tenantCapacities list is not in the documented shape: Not read.'
Initialize-Scenario
Set-Route 'licensing/tenantCapacity' @(@{ Body = @{ tenantCapacities = @() } })
Invoke-Collect
$m = Get-SpendModel
Assert-That ($m.Capacity.State -eq 'Read' -and @($m.Capacity.Row).Count -eq 0 -and @($m.Ledger[0].Rows)[0].Value -eq 'Not read' -and -not $script:Kpi.Contains('Capacity over entitlement (types)')) 'An empty capacity list shows no number and sets no KPI (returned none, not zero).'
Initialize-Scenario
Set-Route 'licensing/tenantCapacity' @(@{ Body = @{ tenantCapacities = @(@{ capacityType = 'Database'; capacityUnits = 'MB'; consumption = @{ } }, @{ capacityType = 'Log'; capacityUnits = 'MB'; totalCapacity = 100; consumption = @{ actual = 40 }; status = 'Available' }) } })
Invoke-Collect
$m = Get-SpendModel
$db = @($m.Capacity.Row | Where-Object Type -eq 'Database')[0]
Assert-That ($null -eq $db.Total -and $null -eq $db.Used -and $null -eq $db.Percent -and $db.State -eq '' -and $m.Capacity.Worst.Type -eq 'Log') 'A total or use that is missing stays empty (Not read); the other types are still worked out.'
# entitlements
Initialize-Scenario
Set-Route 'licensing/environments/[^/]+/entitlements' @(@{ Status = 403; Reason = 'Forbidden' })
Invoke-Collect
$m = Get-SpendModel
Assert-That ($m.Entitlement.State -eq 'Not read' -and $m.Entitlement.Reason -match 'None of the 6 environments answered' -and $m.Entitlement.Reason -match 'HTTP 403 x6') 'Entitlements refused everywhere: Not read with the count and the status.'
Assert-That (@($m.Ledger[1].Rows)[0].Value -eq 'Not read' -and $null -eq (Get-SpendSummary $m).EnvironmentsInCreditOverage) 'Environments in overage is Not read when no entitlement was read, never zero.'
$MaxEntitlementEnvironments = 3
Initialize-Scenario
Invoke-Collect
$m = Get-SpendModel
$MaxEntitlementEnvironments = 0
Assert-That ($m.Entitlement.Cut -and $m.Entitlement.Scanned -eq 3 -and $m.Entitlement.Total -eq 6 -and @($m.Callouts | Where-Object { $_.Title -eq 'Part of the environments was read.' }).Count -eq 1 -and @($m.Ledger[1].Rows)[0].Basis -match 'so this is a floor') 'With -MaxEntitlementEnvironments the page says that the environment counts are a floor.'
$MaxEntitlementEnvironments = 0
Initialize-Scenario
Invoke-Collect
$m = Get-SpendModel
Assert-That (@($m.Callouts | Where-Object { $_.Title -eq 'Some environments did not answer.' }).Count -eq 1 -and @($m.Read | Where-Object { $_.Source -match 'Entitlements' })[0].State -eq 'Partly read') 'An environment that did not answer is called out and the source is Partly read.'
# licenses and the optional subscription read
Initialize-Scenario
Set-Route 'v1.0/subscribedSkus' @(@{ Status = 403; Reason = 'Forbidden' })
Invoke-Collect
$m = Get-SpendModel
Assert-That ($m.Licenses.State -eq 'Not read' -and $m.Licenses.Reason -match 'HTTP 403' -and (Get-CallCount 'directory/subscriptions') -eq 0 -and @($m.Ledger[2].Rows)[0].Value -eq 'Not read') 'SKUs refused: Not read, and the optional subscription read is not even attempted.'
$subCases = @(
    @{ Label = '403'; Answer = @{ Status = 403; Reason = 'Forbidden'; ErrorDetails = '{"error":{"code":"Authorization_RequestDenied","message":"Insufficient privileges."}}' }; Calls = 1; Reason = 'HTTP 403' }
    @{ Label = '404'; Answer = @{ Status = 404; Reason = 'Not Found' }; Calls = 1; Reason = 'HTTP 404' }
    @{ Label = '500'; Answer = @{ Status = 500; Reason = 'Internal Server Error' }; Calls = 1; Reason = 'HTTP 500' }
    @{ Label = 'empty list'; Answer = @{ Body = @{ value = @() } }; Calls = 1; Reason = 'no subscriptions' }
    @{ Label = 'items without skuId'; Answer = @{ Body = @{ value = @(@{ id = 'x' }) } }; Calls = 1; Reason = 'no skuId or status' }
)
foreach ($case in $subCases) {
    Initialize-Scenario
    Set-Route 'v1.0/directory/subscriptions' @($case.Answer)
    Invoke-Collect
    $m = Get-SpendModel
    $l = $m.Licenses
    Assert-That ($l.State -eq 'Read' -and @($l.Row).Count -eq 5 -and $l.SubscriptionState -eq 'Not read' -and $l.SubscriptionReason -match $case.Reason -and $l.TrialsEnding -eq 0) "Subscriptions ($($case.Label)): the SKUs are still shown and the dates are Not read with the reason."
    Assert-That (@($l.Row | Where-Object { $_.Trial -ne '' -or $null -ne $_.NextChange }).Count -eq 0) "Subscriptions ($($case.Label)): no trial flag or date may be invented."
    Assert-That ((Get-CallCount 'v1\.0/directory/subscriptions') -eq $case.Calls) "Subscriptions ($($case.Label)): the optional read should be made $($case.Calls) time(s), not retried (made $(Get-CallCount 'v1\.0/directory/subscriptions'))."
    Assert-That ($m.Licenses.Copilot.Purchased -eq 500 -and @($script:Findings | Where-Object { $_.Id -eq '18.9' -and $_.Status -eq 'Unavailable' }).Count -eq 0) "Subscriptions ($($case.Label)): the finding and the seat numbers do not depend on the optional read."
}
Initialize-Scenario
Set-Route 'v1.0/directory/subscriptions' @(@{ Status = 429; Reason = 'Too Many Requests'; Headers = @{ 'Retry-After' = '3' } })
Invoke-Collect
$l = (Get-SpendModel).Licenses
Assert-That ($l.State -eq 'Read' -and $l.SubscriptionState -eq 'Not read' -and $l.SubscriptionReason -match 'HTTP 429' -and $l.SubscriptionNext -match 'busy') 'A throttled subscription read is Not read and says the service was busy.'
# billing policies and the optional environment read
Initialize-Scenario
Set-Route 'licensing/billingPolicies\?' @(@{ Status = 403; Reason = 'Forbidden' })
Invoke-Collect
$m = Get-SpendModel
Assert-That ($m.Billing.State -eq 'Not read' -and (Get-CallCount 'billingPolicies/[^/]+/environments') -eq 0 -and @($m.Ledger[2].Rows)[2].Value -eq 'Not read' -and @($m.Ledger[2].Rows)[3].Value -ne 'Not read') 'Billing policies refused: Not read, the environment read is not attempted, and the pay-as-you-go environments fall back to the entitlement count.'
foreach ($case in @(
        @{ Label = '403'; Answer = @{ Status = 403; Reason = 'Forbidden' }; Calls = 1; Rest = 'stops' }
        @{ Label = '404'; Answer = @{ Status = 404; Reason = 'Not Found' }; Calls = 2; Rest = 'goes on' }
        @{ Label = '500'; Answer = @{ Status = 500; Reason = 'Internal Server Error' }; Calls = 2; Rest = 'goes on' }
        @{ Label = 'no environmentId'; Answer = @{ Body = @{ value = @(@{ billingPolicyId = 'x' }) } }; Calls = 2; Rest = 'goes on' }
        @{ Label = 'not a list'; Answer = @{ Body = '<html>gateway</html>' }; Calls = 2; Rest = 'goes on' })) {
    Initialize-Scenario
    Set-Route 'billingPolicies/[^/]+/environments' @($case.Answer)
    Invoke-Collect
    $m = Get-SpendModel
    $b = $m.Billing
    Assert-That ($b.State -eq 'Read' -and @($b.Row).Count -eq 2 -and $b.LinkState -eq 'Not read' -and $b.LinkRead -eq 0 -and @($b.Row | Where-Object { $null -ne $_.Environments }).Count -eq 0 -and @($b.Link).Count -eq 0) "Billing environments ($($case.Label)): the policies are listed, their environments are Not read and none is invented."
    Assert-That ($null -eq $b.PayGoEnvironment -and @($m.Ledger[2].Rows)[3].Basis -match 'finding 15\.2' -and @($m.Ledger[2].Rows)[3].Value -eq '2') "Billing environments ($($case.Label)): the pay-as-you-go environments fall back to the entitlement count and say so."
    Assert-That ((Get-CallCount 'billingPolicies/[^/]+/environments') -eq $case.Calls) "Billing environments ($($case.Label)): $($case.Calls) call(s) expected, not retried (made $(Get-CallCount 'billingPolicies/[^/]+/environments'))."
}
Initialize-Scenario
Set-Route 'billingPolicies/b1111111-1111-4111-8111-000000000002/environments' @(@{ Status = 500; Reason = 'Internal Server Error' })
Invoke-Collect
$b = (Get-SpendModel).Billing
Assert-That ($b.LinkState -eq 'Partly read' -and $b.LinkRead -eq 1 -and $b.LinkTotal -eq 2 -and $b.PayGoEnvironment -eq 2 -and $b.LinkReason -match 'floor') 'One policy read and one not: Partly read, and the count of environments is called a floor.'
Initialize-Scenario
Set-Route 'billingPolicies/b1111111-1111-4111-8111-000000000001/environments' @(@{ Body = @{ value = @() } })
Invoke-Collect
$b = (Get-SpendModel).Billing
Assert-That ($b.LinkState -eq 'Read' -and $b.PayGoEnvironment -eq 0 -and @($b.Row | Where-Object { $_.Environments -eq 0 }).Count -eq 2) 'A policy that lists no environments (returned none) is shown as 0 linked, while a policy that could not be read never is.'
# spending policies and the balance
Initialize-Scenario
Set-Route 'costManagement' @(@{ Status = 403; Reason = 'Forbidden' })
Invoke-Collect
$m = Get-SpendModel
Assert-That ($m.Policies.State -eq 'Not read' -and $m.Balance.State -eq 'Not read' -and $m.Policies.Reason -match 'HTTP 403' -and $m.Licenses.State -eq 'Read') 'Spending policies and balance refused: Not read with the status, and the licenses are unaffected.'
Initialize-Scenario
Set-Route 'getTenantCreditBalance' @(@{ Body = @{ something = 'else' } })
Invoke-Collect
$m = Get-SpendModel
Assert-That ($m.Balance.State -ne 'Read' -or @($m.Balance.Row).Count -eq 0) 'A balance answer in a different shape shows no number.'
Assert-That ($m.Policies.State -eq 'Read' -and @($m.Policies.Row).Count -eq 3) 'A balance in a different shape does not hide the spending policies.'
# the gates
$gate = @(
    @{ Label = '-SkipEntra'; Set = { $script:SkipEntra = [switch]$true }; Undo = { $script:SkipEntra = [switch]$false }; Text = '-SkipEntra' }
    @{ Label = '-SkipM365Copilot'; Set = { $script:SkipM365Copilot = [switch]$true }; Undo = { $script:SkipM365Copilot = [switch]$false }; Text = '-SkipM365Copilot' }
    @{ Label = '-AuthMethod Token'; Set = { $script:AuthMethod = 'Token' }; Undo = { $script:AuthMethod = $script:OriginalAuthMethod }; Text = '-AuthMethod Token' })
$script:OriginalAuthMethod = $AuthMethod
foreach ($g in $gate) {
    & $g.Set
    Initialize-Scenario
    Invoke-Collect
    $m = Get-SpendModel
    & $g.Undo
    Assert-That ((Get-CallCount 'graph\.microsoft\.com') -eq 0) "$($g.Label): no call to Microsoft Graph (so not the optional subscription read either)."
    Assert-That ($m.Licenses.State -eq 'Not read' -and $m.Licenses.Reason -match [regex]::Escape($g.Text) -and $m.Policies.State -eq 'Not read' -and $m.Balance.State -eq 'Not read' -and $m.Licenses.SubscriptionState -eq 'Not read') "$($g.Label): the license, policy and balance sections say why they were not read."
    Assert-That ($m.Capacity.State -eq 'Read' -and $m.Credits.State -eq 'Read' -and $m.Entitlement.State -eq 'Read' -and $m.Billing.State -eq 'Read') "$($g.Label): the Power Platform sections are still read."
    Assert-That (@($m.Ledger[2].Rows)[0].Value -eq 'Not read' -and @($m.Ledger[2].Rows)[0].Basis -match [regex]::Escape($g.Text)) "$($g.Label): the seats number is Not read and names the switch."
}
$SkipUsage = [switch]$true
Initialize-Scenario
Invoke-Collect -NoUsage
$m = Get-SpendModel
$SkipUsage = [switch]$false
Assert-That ($m.Credits.State -eq 'Not read' -and $m.Credits.Reason -match '-SkipUsage' -and $m.Capacity.State -eq 'Read') 'With -SkipUsage the credits are Not read and the reason names the switch.'
# nothing read at all
Initialize-SpendState
Assert-That ($null -eq (Get-SpendModel) -and $null -eq (Get-SpendSummary $null) -and @(Export-SpendFile -Dir ([System.IO.Path]::GetTempPath()) -Model $null).Count -eq 0 -and (Get-HtmlSpend @{ Spend = $null }) -eq '' -and (Get-DocxSpend @{ Spend = $null }) -eq '') 'With nothing read there is no model, no summary, no file and no section.'
Initialize-Scenario
$script:Routes.Clear()
Set-Route '.' @(@{ Status = 403; Reason = 'Forbidden' })
Invoke-Collect
Assert-That ($null -eq (Get-SpendModel)) 'When every source is refused there is nothing to show: no page (the findings and the appendix carry the access problems).'
Initialize-Scenario
Set-Route 'licensing/entitlements|licensing/environments|copilotstudio|graph\.microsoft\.com|billingPolicies' @(@{ Status = 403; Reason = 'Forbidden' })
Invoke-Collect
$m = Get-SpendModel
Assert-That ($null -ne $m -and $m.Capacity.State -eq 'Read' -and $m.Credits.State -eq 'Not read' -and $m.Licenses.State -eq 'Not read' -and $m.Billing.State -eq 'Not read' -and $m.Entitlement.State -eq 'Not read') 'When only capacity answers the page still exists and every other section says Not read.'
Assert-That ((@($m.Ledger | ForEach-Object { @($_.Rows) } | Where-Object { $_.Value -eq 'Not read' }).Count) -eq 6) 'Six of the seven ledger numbers say Not read when only capacity answers.'

# ---- 4 to 8: the outputs, from hostile data
$root = if ($KeepReportPath) { New-Item -ItemType Directory -Force -Path $KeepReportPath | Select-Object -ExpandProperty FullName } else { Join-Path ([System.IO.Path]::GetTempPath()) ('ppcs-spend-' + [guid]::NewGuid().ToString('N')) }
New-Item -ItemType Directory -Force -Path $root | Out-Null
$evil = @{
    Script = '<script>window.__pwn=1</script>'; Img = '<img src=x onerror=window.__pwn=2>'; Close = '</script><script>window.__pwn=3</script>'
    Quote = "x' onmouseover='window.__pwn=4' y='"; DQuote = 'x" onfocus="window.__pwn=5" autofocus="'; Svg = '<svg/onload=window.__pwn=7>'; Style = '</style><style>body{display:none}</style>'
}
$payload = (($evil.Keys | Sort-Object | ForEach-Object { $evil[$_] }) -join ' ')
$emoji = [char]::ConvertFromUtf32(0x1F600)
$hostile = @{
    Prod = "Secret Env Alpha $payload"; Default = '=HYPERLINK("http://evil.example")'; Sandbox = "Plain $emoji env"; Dev = ('Long ' + ('LONGTEXT' * 400)); Finance = "+cmd|'/C calc'!A0 Secret Env Beta"
    Billing = "Secret Billing Policy $payload =cmd|'/C calc'!A0"; Sku = "SKU_$payload"; Spend = "Secret Spending Policy $payload"
    Product = "Product $payload"; Feature = '=SUM(1+1)'; Feature2 = "@feature $([char]1)ctrl"; Feature3 = "-2+3 $payload"; Channel = "+cmd $payload"; Model = "Model $emoji"; ReportEnv = 'Secret Orphan Env'
}
function Initialize-ReportState {
    param([hashtable]$Name = @{}, [string]$Credits = 'report', [scriptblock]$Setup)
    Initialize-Scenario -Name $Name -Credits $Credits
    if ($Setup) { & $Setup }
    foreach ($t in 1, 2, 3, 5, 6, 7, 8, 9, 10, 11, 12, 13, 14, 15, 16, 17, 18) { Add-Finding -Id "$t.1" -Title "Area $t check" -Status Pass }
    $script:Inventory = $null; $script:PolicyModel = $null; $script:AgentView = @()
    Invoke-Collect
    $script:Auth.User = 'tester@tenantcorp.test'
}
function Get-OfficeXml {
    param([string]$Path)
    $zip = [System.IO.Compression.ZipFile]::OpenRead($Path)
    try {
        $sb = New-Object System.Text.StringBuilder
        foreach ($e in $zip.Entries) { if ($e.FullName -match '\.(xml|rels)$') { $r = New-Object System.IO.StreamReader($e.Open(), [System.Text.Encoding]::UTF8); [void]$sb.Append($r.ReadToEnd()); $r.Dispose() } }
        return $sb.ToString()
    }
    finally { $zip.Dispose() }
}
function Read-CsvCells {
    param([string]$Path)
    $rows = @(Import-Csv -LiteralPath $Path)
    $cells = New-Object System.Collections.Generic.List[string]
    foreach ($r in $rows) { foreach ($p in $r.PSObject.Properties) { [void]$cells.Add([string]$p.Value) } }
    return [pscustomobject]@{ Rows = $rows; Cells = $cells }
}

Initialize-ReportState -Name $hostile
Assert-That ($script:StepErrors.Count -eq 0) "No collection step should fail on hostile data (found: $($script:StepErrors -join ' | '))."
$dir = Join-Path $root 'hostile'
New-Item -ItemType Directory -Force -Path $dir | Out-Null
$findingCount = $script:Findings.Count
$htmlPath = Write-Report -Dir $dir -Started (Get-Date)
$html = [System.IO.File]::ReadAllText($htmlPath)
$m = Get-SpendModel
Assert-That (@($script:Limitations | Where-Object { $_.Area -in @('Word report', 'PowerPoint deck', 'Spend and capacity page', 'Spend and capacity') }).Count -eq 0) "No page, Word or PowerPoint limitation expected (found: $(@($script:Limitations | ForEach-Object { $_.Area + ': ' + $_.Text }) -join ' | '))."
Assert-That ($script:Findings.Count -eq $findingCount) 'Writing the report with the page must not add a finding.'
# 4: html
foreach ($k in $evil.Keys) { Assert-That (-not $html.Contains($evil[$k])) "Hostile $k`: the raw payload should not appear in report.html." }
Assert-That ($html.Contains('&lt;script&gt;window.__pwn=1&lt;/script&gt;')) 'Hostile text should be shown, encoded.'
Assert-That ($html -notmatch '(?i)<script[^>]*>\s*window\.__pwn' -and $html -notmatch '(?i)<img\s' -and $html -notmatch '(?i)<svg/') 'No hostile element should be created.'
$tags = @([regex]::Matches($html, '<[A-Za-z][^>]*>') | ForEach-Object { $_.Value -replace "='[^']*'", "=''" -replace '="[^"]*"', '=""' })
Assert-That (@($tags | Where-Object { $_ -match '(?i)\son[a-z]+\s*=' }).Count -eq 0) 'No tag should carry an event handler attribute.'
Assert-That (@($tags | Where-Object { $_ -match "(?i)(href|src|action)\s*=\s*['""]?\s*(javascript|data|vbscript):" }).Count -eq 0) 'No link should use javascript:, data: or vbscript:.'
Assert-That ($html -match "<section class='panel' id='spend'>" -and $html -match "href='#spend'") 'The page should be in report.html and in the navigation.'
$frag = Get-HtmlSpend @{ Spend = $m }
$tail = $html.Substring($html.IndexOf("<section class='panel' id='spend'>"))
Assert-That ($tail.StartsWith($frag)) 'The page in report.html should be the page the model builds (no stray markup before the next page).'
Assert-That ($frag.Length -gt 8000 -and $frag -notmatch '(?i)<script') 'The page should be written and use no script of its own.'
Assert-That (([regex]::Matches($frag, "class='lgrow'")).Count -eq 7 -and ([regex]::Matches($frag, '<h2>')).Count -eq 1 -and $frag -match "id='spend-read'" -and $frag -match "class='lead'") 'The page has one H2, a lead sentence, a seven-number ledger and a "What this page read" block.'
$hrefs = @([regex]::Matches($frag, "href='([^']*)'") | ForEach-Object { $_.Groups[1].Value })
Assert-That (@($hrefs | Where-Object { $_ -notmatch '^#' -and $_ -notmatch '^https://learn\.microsoft\.com/en-us/' }).Count -eq 0) "Links on the page should be in-page or Microsoft Learn only (found: $((@($hrefs | Where-Object { $_ -notmatch '^#' -and $_ -notmatch '^https://learn\.microsoft\.com/' }) | Select-Object -First 3) -join ', '))."
$allIds = @([regex]::Matches($html, " id='([^']+)'") | ForEach-Object { $_.Groups[1].Value })
$missing = @($hrefs | Where-Object { $_ -match '^#' } | ForEach-Object { $_.Substring(1) } | Select-Object -Unique | Where-Object { $allIds -notcontains $_ })
Assert-That ($missing.Count -eq 0) "Every in-page link should point at an element (missing: $($missing -join ', '))."
# 5: it reads without JavaScript, with names for tables and controls
Assert-That ((([regex]::Matches($frag, '<table')).Count -ge 12) -and $frag -match "<details" -and $frag -match "<thead>" -and $frag -match "scope='col'") 'The page uses real tables with header cells and plain details, so it reads without JavaScript.'
Assert-That ($frag -match "class='nr'") 'A value that was not read should be written as Not read in the cell.'
Assert-That ($frag -match [regex]::Escape('Secret Env Alpha &lt;/script&gt;&lt;script&gt;')) 'Environment names should be shown, encoded.'
Assert-That ($frag -match "Plain (&#128512;|$emoji) env") 'Emoji in a name should survive.'
Assert-That ($frag -notmatch '(?i)\$\s?\d|\bUSD\b|\bEUR\b|\bGBP\b|[\u20AC\u00A3]') 'The page speaks of credits and capacity units, never of money.'
$sections = @([regex]::Matches($frag, "<details style='margin:var\(--s-3\) 0'><summary[^>]*>([^<]+)</summary>") | ForEach-Object { $_.Groups[1].Value })
Assert-That ($sections.Count -ge 4 -and @($sections | Where-Object { $_.Trim().Length -lt 5 }).Count -eq 0) 'Every disclosure should have a summary line.'
# CSV
$csvNames = @('capacity.csv', 'credit-consumption.csv', 'environment-entitlements.csv', 'licenses.csv', 'billing-policies.csv')
foreach ($n in $csvNames) { Assert-That (Test-Path -LiteralPath (Join-Path $dir $n)) "$n should be written." }
foreach ($n in $csvNames) {
    $cv = Read-CsvCells (Join-Path $dir $n)
    $bad = @($cv.Cells | Where-Object { $_ -match '^[=+\-@\t\r]' -and $_ -notmatch '^-?\d+(\.\d+)?$' })
    Assert-That ($bad.Count -eq 0) "$n`: no cell may start a formula (found $($bad.Count): $((@($bad) | Select-Object -First 2) -join ' | '))."
}
$cap = Read-CsvCells (Join-Path $dir 'capacity.csv')
Assert-That ($cap.Rows.Count -eq 8 -and @($cap.Rows | Where-Object Kind -eq 'Capacity type').Count -eq 5 -and @($cap.Rows | Where-Object { $_.CapacityType -eq 'TrialDatabase' })[0].PercentUsed -eq '') 'capacity.csv: 5 types and 3 parts of the database total; a type with no total has an empty share (not read), never 0.'
$crd = Read-CsvCells (Join-Path $dir 'credit-consumption.csv')
$tot = @($crd.Rows | Where-Object { $_.Dimension -eq 'Total' -and $_.Name -match '^All credits' })[0]
Assert-That ($crd.Rows.Count -eq 21 -and [double]$tot.Credits -eq 21625.5 -and [double]$tot.Billed -eq 15900.5 -and [double]$tot.NotBilled -eq 5725 -and @($crd.Rows | Where-Object Dimension -eq 'Environment').Count -eq 4) "credit-consumption.csv: long format, exact totals to two decimals (found $($crd.Rows.Count) rows)."
$ee = Read-CsvCells (Join-Path $dir 'environment-entitlements.csv')
Assert-That ($ee.Rows.Count -eq 8 -and @($ee.Rows | Where-Object Entitlement -eq 'MCSMessages').Count -eq 4) 'environment-entitlements.csv: every entitlement row of every environment that answered.'
$lc = Read-CsvCells (Join-Path $dir 'licenses.csv')
Assert-That ($lc.Rows.Count -eq 5 -and @($lc.Rows | Where-Object { $_.IncludesMicrosoft365Copilot -eq 'Yes' }).Count -eq 1 -and @($lc.Rows | Where-Object { $_.Sku -eq 'SPE_E5' })[0].Trial -eq '') 'licenses.csv: every SKU; a SKU with no subscription has an empty trial flag (not read).'
$bp = Read-CsvCells (Join-Path $dir 'billing-policies.csv')
Assert-That ($bp.Rows.Count -eq 3 -and @($bp.Rows | Where-Object { $_.Environments -eq 'None linked' }).Count -eq 1) 'billing-policies.csv: one row for each linked environment and one for a policy with none.'
Assert-That (-not (Test-Path -LiteralPath (Join-Path $dir 'spend.csv')) -and @(Get-ChildItem -LiteralPath $dir -Filter '*.csv' | Where-Object { $_.Name -in $csvNames }).Count -eq 5) 'Only the five spend files should be new.'
# 7: Word and PowerPoint
$docxXml = Get-OfficeXml (Join-Path $dir 'report.docx')
$pptxXml = Get-OfficeXml (Join-Path $dir 'report.pptx')
Assert-That ($docxXml -match 'Spend and capacity' -and $docxXml -match 'Allocations by environment' -and $docxXml -match 'What this section read' -and $docxXml -match '21,626') 'The Word report should have the section with the same credit total.'
Assert-That ($pptxXml -match 'Credits, seats and billing' -and $pptxXml -match '21,626' -and ([regex]::Matches($pptxXml, '<a:t>Spend and capacity</a:t>')).Count -ge 2) 'The deck should have the two slides with the same credit total.'
Assert-That ($docxXml -match 'credit-consumption\.csv' -and $docxXml -match 'billing-policies\.csv') 'The Word appendix should list the new files.'
foreach ($k in $evil.Keys) { Assert-That (-not $docxXml.Contains($evil[$k]) -and -not $pptxXml.Contains($evil[$k])) "Hostile $k`: the raw payload should not appear in the Office files (it must be escaped)." }
Assert-That ($docxXml -notmatch '(?i)Target="https://[^"]*(evil|secret)' -and $pptxXml -notmatch '(?i)Target="https://[^"]*(evil|secret)') 'Text from the tenant should never become a link in an Office file.'
Assert-That ($docxXml -notmatch '(?i)instrText[^>]*>[^<]*(cmd|calc)') 'Tenant text should never become a field instruction.'
Assert-That ($docxXml -notmatch ('LONGTEXT' * 100) -and $pptxXml -notmatch ('LONGTEXT' * 100)) 'A very long value should be cut in the Office files.'
Assert-That ($docxXml -notmatch '[\x00-\x08\x0B\x0C\x0E-\x1F]' -and $pptxXml -notmatch '[\x00-\x08\x0B\x0C\x0E-\x1F]') 'No control character may reach an Office file.'
Assert-That (([regex]::Matches($pptxXml, 'sz="(\d+)"') | ForEach-Object { [int]$_.Groups[1].Value } | Where-Object { $_ -lt 1000 -and $_ -gt 0 }).Count -eq 0) 'No text on the spend slides may be smaller than 10 points.'
# 8: the run summary and -Format
$sj = Get-Content -LiteralPath (Join-Path $dir 'run-summary.json') -Raw | ConvertFrom-Json
$sp = $sj.Spend
Assert-That ($null -ne $sp -and $sp.CreditsConsumed -eq 21626 -and $sp.CapacityTypes -eq 5 -and $sp.CapacityTypesOverEntitlement -eq 2 -and $sp.CopilotSeatsAssigned -eq 420 -and $sp.BillingPolicies -eq 2 -and $sp.EnvironmentsOnPayAsYouGo -eq 2 -and @($sp.Files).Count -eq 5) 'The run summary should carry the Spend block with the same numbers.'
Assert-That ((ConvertTo-Json -InputObject $sp -Depth 5) -notmatch 'Secret|LONGTEXT|Contoso') 'The Spend block of the run summary holds no name from the tenant.'
Assert-That ($script:Kpi['Credits consumed (window)'] -eq $sp.CreditsConsumed -and $script:Kpi['Capacity over entitlement (types)'] -eq $sp.CapacityTypesOverEntitlement) 'The KPIs and the run summary should agree.'
$dirF = Join-Path $root 'format-html'
New-Item -ItemType Directory -Force -Path $dirF | Out-Null
$Format = @('Html')
[void](Write-Report -Dir $dirF -Started (Get-Date))
$Format = @('All')
Assert-That ((Test-Path (Join-Path $dirF 'report.html')) -and -not (Test-Path (Join-Path $dirF 'report.docx')) -and -not (Test-Path (Join-Path $dirF 'report.pptx')) -and (Test-Path (Join-Path $dirF 'credit-consumption.csv')) -and (Test-Path (Join-Path $dirF 'capacity.csv'))) '-Format Html should write the HTML report and the CSV files, not the Word report or the deck.'
$dirP = Join-Path $root 'format-pptx'
New-Item -ItemType Directory -Force -Path $dirP | Out-Null
$Format = @('Pptx')
[void](Write-Report -Dir $dirP -Started (Get-Date))
$Format = @('All')
Assert-That ((Test-Path (Join-Path $dirP 'report.pptx')) -and -not (Test-Path (Join-Path $dirP 'report.html')) -and -not (Test-Path (Join-Path $dirP 'report.docx')) -and (Test-Path (Join-Path $dirP 'licenses.csv'))) '-Format Pptx should write the deck and the CSV files only.'
# the insight route in the files: no billed split, and the page says so
Initialize-ReportState -Credits insight
$dirI = Join-Path $root 'insight'
New-Item -ItemType Directory -Force -Path $dirI | Out-Null
$htmlI = [System.IO.File]::ReadAllText((Write-Report -Dir $dirI -Started (Get-Date)))
$crdI = Read-CsvCells (Join-Path $dirI 'credit-consumption.csv')
$totI = @($crdI.Rows | Where-Object { $_.Dimension -eq 'Total' -and $_.Name -match '^All credits' })[0]
Assert-That ([double]$totI.Credits -eq 17300 -and $totI.Billed -eq '' -and $totI.NotBilled -eq '') 'The older route has no billed and not billed split: those cells are empty, never 0.'
Assert-That ($htmlI -match 'Credits came from the older call' -and $htmlI -match 'older entitlement insight call' -and $htmlI -notmatch 'billed credits are shown apart') 'The page should say that the older call answered.'
# only capacity answered: a page full of Not read
Initialize-Scenario
Set-Route 'licensing/entitlements|licensing/environments|copilotstudio|graph\.microsoft\.com|billingPolicies' @(@{ Status = 403; Reason = 'Forbidden' })
foreach ($t in 1, 2, 3, 5, 6, 7, 8, 9, 10, 11, 12, 13, 14, 15, 16, 17, 18) { Add-Finding -Id "$t.1" -Title "Area $t check" -Status Pass }
$script:Inventory = $null; $script:PolicyModel = $null; $script:AgentView = @()
Invoke-Collect
$dirN = Join-Path $root 'partial'
New-Item -ItemType Directory -Force -Path $dirN | Out-Null
$htmlN = [System.IO.File]::ReadAllText((Write-Report -Dir $dirN -Started (Get-Date)))
$fragN = $htmlN.Substring($htmlN.IndexOf("<section class='panel' id='spend'>"))
Assert-That ($fragN -match "id='spend-capacity'" -and ([regex]::Matches($fragN, 'Not read')).Count -ge 8 -and (Test-Path (Join-Path $dirN 'capacity.csv')) -and -not (Test-Path (Join-Path $dirN 'licenses.csv')) -and -not (Test-Path (Join-Path $dirN 'credit-consumption.csv'))) 'When only capacity answers the page says Not read for the rest and writes only the files that have rows.'
$docxN = Get-OfficeXml (Join-Path $dirN 'report.docx')
$pptxN = Get-OfficeXml (Join-Path $dirN 'report.pptx')
Assert-That ($docxN -match 'Not read' -and $pptxN -match 'Not read' -and $docxN -match 'Spend and capacity' -and $pptxN -match 'Credits, seats and billing') 'Word and PowerPoint should also say Not read when only capacity answers.'

# ---- 7: -Redact
Initialize-ReportState -Name $hostile
$script:Redaction.Active = $true
try {
    $dirR = Join-Path $root 'redacted'
    New-Item -ItemType Directory -Force -Path $dirR | Out-Null
    $null = Write-Report -Dir $dirR -Started (Get-Date)
    $texts = @{}
    foreach ($f in @(Get-ChildItem -LiteralPath $dirR -Recurse -File)) {
        if ($f.Extension -in @('.docx', '.pptx')) { $texts[$f.Name] = (Get-OfficeScanText -Path $f.FullName) }
        elseif ($f.Extension -in @('.html', '.csv', '.json')) { $texts[$f.Name] = [System.IO.File]::ReadAllText($f.FullName) }
    }
    $raw = @('Secret Env Alpha', 'Secret Env Beta', 'Secret Billing Policy', 'Secret Spending Policy', 'Secret Orphan Env', 'a2222222-2222-4222-8222-000000000009', 'a2222222-2222-4222-8222-000000000008', 'b1111111-1111-4111-8111-000000000001', 'e0000000-0000-4000-8000-000000000001', 'e0000000-0000-4000-8000-0000000000f9', 'tester@tenantcorp.test', 'Contoso Production', 'rg-copilot')
    foreach ($name in $texts.Keys) {
        $t = $texts[$name]
        $t2 = if ($name -like '*.html') { Convert-HtmlText -Html $t -Scan } else { $t }
        foreach ($needle in $raw) { Assert-That (-not $t2.Contains($needle)) "Redacted $name`: '$needle' should not appear." }
    }
    foreach ($n in $csvNames) { Assert-That ($texts.ContainsKey($n)) "Redacted: $n should be written." }
    Assert-That ($texts['environment-entitlements.csv'] -match 'Environment \d{3}' -and $texts['credit-consumption.csv'] -match 'Environment \d{3}' -and $texts['billing-policies.csv'] -match '"[A-Za-z]+ \d{3}"') 'Redacted CSV files should hold pseudonyms for environments and policies.'
    Assert-That ($texts['report.html'] -match 'Environment \d{3}' -and $texts['report.docx'] -match 'Environment \d{3}' -and $texts['report.pptx'] -match 'Environment \d{3}') 'Redacted outputs should hold pseudonyms.'
    $check = Test-RedactionOutput -Dir $dirR
    Assert-That ($check.Count -eq 0) "The post-write redaction check should find nothing (found $($check.Count) in $(@($check.Survivors | ForEach-Object { $_.File }) -join ', '))."
    # the check must cover the new files: plant a real name in a copy of a new CSV
    [System.IO.File]::AppendAllText((Join-Path $dirR 'billing-policies.csv'), "`n""$($hostile.Billing)""", (New-Object System.Text.UTF8Encoding($true)))
    $check2 = Test-RedactionOutput -Dir $dirR
    Assert-That ($check2.Count -gt 0 -and (@($check2.Survivors | ForEach-Object { $_.File }) -contains 'billing-policies.csv')) 'The post-write redaction check should read the new CSV files.'
}
finally { $script:Redaction.Active = $false }

# ---- 9: the Summary and the Spend page rate the highest capacity use with one rule, and a use that was not read is not 0 percent
# (Variable names are not case-sensitive: $spend and $kpi would overwrite the script's own $script:Spend and $script:Kpi, so the rows below are $spendRow and $kpiRow.)
function New-CapacityType {
    param([string]$Type, [double]$Total, $Used, [string]$Status = 'Available', [string]$Units = 'MB')
    return @{ capacityType = $Type; capacityUnits = $Units; totalCapacity = $Total; status = $Status; consumption = $(if ($null -ne $Used) { @{ actual = $Used } } else { @{} }) }
}
function Set-CapacityRoute {
    param([object[]]$Row)
    Set-Route 'licensing/tenantCapacity' @(@{ Body = @{ tenantCapacities = @($Row) } })
}
# The capacity step as the script runs it, and one more number so that the Summary has a ledger to draw.
function Invoke-CapacityStep {
    param([object[]]$Row)
    Initialize-Scenario
    Set-CapacityRoute $Row
    $null = Test-Capacity 6>$null
    $script:Kpi['Environments'] = 6
}
# The value, the basis and the state word of every ledger row with this label.
function Get-LedgerRowText {
    param([string]$Html, [string]$Label)
    $pat = "<dt>(?:<a [^>]*>)?$([regex]::Escape($Label))(?:</a>)?</dt><dd class='v'>([^<]*)</dd><dd class='basis'>([^<]*)</dd><dd class='state'>(?:<i class='ts [a-z]+'>([^<]*)</i>)?"
    return @([regex]::Matches($Html, $pat) | ForEach-Object { [pscustomobject]@{ Value = [System.Net.WebUtility]::HtmlDecode($_.Groups[1].Value); Basis = [System.Net.WebUtility]::HtmlDecode($_.Groups[2].Value); State = $_.Groups[3].Value } })
}
# The texts of the first row of a Word or PowerPoint table whose first cell is Marker (and that has at least MinCells texts: the Summary lists the capacity types that are over their
# entitlement in a two-column table of its own, and the row of the capacity table is the one this test reads).
function Get-OfficeRowText {
    param([string]$Xml, [string]$Marker, [int]$MinCells = 0)
    foreach ($m in [regex]::Matches($Xml, '(?s)<(?:w:tr|a:tr)[ >].*?</(?:w:tr|a:tr)>')) {
        $t = @([regex]::Matches($m.Value, '<(?:w:t|a:t)(?: [^>]*)?>([^<]*)</(?:w:t|a:t)>') | ForEach-Object { [System.Net.WebUtility]::HtmlDecode($_.Groups[1].Value) })
        if ($t.Count -gt 0 -and $t.Count -ge $MinCells -and $t[0] -eq $Marker) { return , $t }
    }
    return $null
}
function Get-SummaryHtml {
    param([string]$Html)
    $i = $Html.IndexOf("<section class='panel' id='summary'>")
    if ($i -lt 0) { return '' }
    $j = $Html.IndexOf("<section class='panel'", $i + 10)
    if ($j -lt 0) { $j = $Html.Length }
    return $Html.Substring($i, $j - $i)
}
$rate = @(
    @{ Name = '93 percent'; Row = @((New-CapacityType Database 102400 95232)); Expect = 'Watch' }
    @{ Name = '80 percent'; Row = @((New-CapacityType Database 102400 81920)); Expect = 'OK' }
    @{ Name = 'exactly 100 percent'; Row = @((New-CapacityType Database 102400 102400)); Expect = 'Watch' }
    @{ Name = '110 percent and not covered'; Row = @((New-CapacityType Database 102400 112640 NotAvailable)); Expect = 'Needs action' }
    @{ Name = '120 percent but covered by the service'; Row = @((New-CapacityType Database 102400 51200), (New-CapacityType Log 51200 61440 AvailableByOverflow)); Expect = 'Watch' }
    @{ Name = '60 percent while another type needs action'; Row = @((New-CapacityType Database 102400 61440), (New-CapacityType FinOpsDatabase 1024 2048 NotAvailable)); Expect = 'Needs action'; Basis = 'Finance and operations database' }
    @{ Name = '60 percent'; Row = @((New-CapacityType Database 102400 61440)); Expect = 'OK' }
)
foreach ($case in $rate) {
    Invoke-CapacityStep $case.Row
    $m = Get-SpendModel
    $spendRow = @($m.Ledger[0].Rows)[0]
    $kpiRow = Get-KpiRow -Name 'Highest Dataverse capacity use %'
    Assert-That ($spendRow.State -eq $case.Expect) "Capacity ($($case.Name)): the Spend page should say '$($case.Expect)' (it says '$($spendRow.State)')."
    Assert-That ($kpiRow.State -eq $spendRow.State) "Capacity ($($case.Name)): the Summary says '$($kpiRow.State)' and the Spend page says '$($spendRow.State)'; they should be one rule."
    if ($case.Basis) { Assert-That ($kpiRow.Basis -match $case.Basis) "Capacity ($($case.Name)): the Summary should name the type that needs action (its basis is '$($kpiRow.Basis)')." }
}
$unread = @(
    @{ Name = 'only an add-on type'; Row = @((New-CapacityType FinOpsDatabase 1024 512)) }
    @{ Name = 'a total of zero'; Row = @((New-CapacityType Database 0 512)) }
    @{ Name = 'a total and no use'; Row = @((New-CapacityType Database 102400 $null)) }
)
foreach ($case in $unread) {
    Invoke-CapacityStep $case.Row
    $m = Get-SpendModel
    Assert-That (-not $script:Kpi.Contains('Highest Dataverse capacity use %')) "Capacity ($($case.Name)): no use can be worked out, so the KPI should be absent (found $($script:Kpi['Highest Dataverse capacity use %']))."
    Assert-That (@($script:Kpi.Keys | Where-Object { $_ -like 'Highest capacity use:*' }).Count -eq 0) "Capacity ($($case.Name)): the numbers that complete the KPI should be absent as well."
    Assert-That (@($m.Ledger[0].Rows)[0].Value -eq 'Not read') "Capacity ($($case.Name)): the Spend page should say Not read."
    $sum = @(Get-LedgerRowText (Get-HtmlBriefNumber @{ Diff = $null } @{}) 'Dataverse capacity: highest use')
    Assert-That ($sum.Count -ge 1 -and $sum[0].Value -eq 'Not read' -and $sum[0].State -eq '' -and $sum[0].Basis -match 'both a total above zero and a use') "Capacity ($($case.Name)): the Summary should say Not read and why (found '$($sum[0].Value)' / '$($sum[0].State)' / '$($sum[0].Basis)')."
}
Initialize-Scenario
Set-Route 'licensing/tenantCapacity' @(@{ Status = 403; Reason = 'Forbidden'; ErrorDetails = '{"error":{"code":"Nope","message":"Not for you."}}' })
$null = Test-Capacity 6>$null
$script:Kpi['Environments'] = 6
$sum = @(Get-LedgerRowText (Get-HtmlBriefNumber @{ Diff = $null } @{}) 'Dataverse capacity: highest use')
Assert-That (-not $script:Kpi.Contains('Highest Dataverse capacity use %') -and $sum.Count -ge 1 -and $sum[0].Value -eq 'Not read' -and $sum[0].Basis -match 'HTTP 403') "A refused capacity call: the Summary should say Not read with the status (found '$($sum[0].Basis)')."
Invoke-CapacityStep @((New-CapacityType Database 102400 95232))
$f153 = Get-FindingBy '15.3' 'Dataverse capacity*'
Assert-That ($script:Kpi['Highest Dataverse capacity use %'] -eq 93 -and $script:Kpi['Highest capacity use: type'] -eq 'Database' -and $script:Kpi['Highest capacity use: used'] -eq 95232 -and $script:Kpi['Highest capacity use: total'] -eq 102400 -and $f153.Value -match 'capacity: 93%') 'A use that was worked out keeps its KPI value and the numbers that complete it, the same as finding 15.3.'
# the same state in report.html (the Summary and the Spend page) and in report.docx
Initialize-ReportState -Setup { Set-CapacityRoute @((New-CapacityType Database 102400 95232)) }
$dirC = Join-Path $root 'capacity-rule'
New-Item -ItemType Directory -Force -Path $dirC | Out-Null
$htmlC = [System.IO.File]::ReadAllText((Write-Report -Dir $dirC -Started (Get-Date)))
$sumRows = @(Get-LedgerRowText (Get-SummaryHtml $htmlC) 'Dataverse capacity: highest use')
$spendRows = @(Get-LedgerRowText $htmlC 'Highest Dataverse storage use (database)')
Assert-That ($sumRows.Count -eq 2 -and $spendRows.Count -eq 1 -and $spendRows[0].State -eq 'Watch' -and @($sumRows | Where-Object { $_.State -ne 'Watch' -or $_.Value -ne '93%' }).Count -eq 0) "report.html: at 93 percent the Summary (key numbers and all numbers) and the Spend page should both say Watch (found $(($sumRows | ForEach-Object { $_.State }) -join ', ') and $(($spendRows | ForEach-Object { $_.State }) -join ', '))."
$wordRow = Get-OfficeRowText (Get-OfficeXml (Join-Path $dirC 'report.docx')) 'Dataverse capacity: highest use'
Assert-That ($null -ne $wordRow -and $wordRow[-1] -eq 'Watch' -and $wordRow[1] -eq '93%') "report.docx: the key numbers should say Watch for 93 percent (found '$($wordRow -join ' | ')')."
# a capacity type named with markup, above its entitlement and not covered: the Summary names it in its basis as text and nothing is written raw
$hostileType = "SecretCapType $payload"
Initialize-ReportState -Setup { Set-CapacityRoute @((New-CapacityType Database 102400 61440), (New-CapacityType $hostileType 1024 2048 NotAvailable)) }
$dirH = Join-Path $root 'capacity-hostile'
New-Item -ItemType Directory -Force -Path $dirH | Out-Null
$htmlH = [System.IO.File]::ReadAllText((Write-Report -Dir $dirH -Started (Get-Date)))
$docxH = Get-OfficeXml (Join-Path $dirH 'report.docx')
$officeH = $docxH + (Get-OfficeXml (Join-Path $dirH 'report.pptx'))
foreach ($k in $evil.Keys) { Assert-That (-not $htmlH.Contains($evil[$k]) -and -not $officeH.Contains($evil[$k])) "A hostile capacity type ($k): the raw payload should not appear in report.html, report.docx or report.pptx." }
$sumH = @(Get-LedgerRowText (Get-SummaryHtml $htmlH) 'Dataverse capacity: highest use')
Assert-That ($sumH.Count -eq 2 -and @($sumH | Where-Object { $_.State -ne 'Needs action' -or -not $_.Basis.Contains("; also needs action: $hostileType") }).Count -eq 0) "report.html: the Summary should say Needs action and name the type that needs action as text (found '$(($sumH | ForEach-Object { $_.State + ' / ' + $_.Basis }) -join ' | ')')."
$wordH = Get-OfficeRowText $docxH 'Dataverse capacity: highest use'
Assert-That ($null -ne $wordH -and $wordH[-1] -eq 'Needs action' -and ($wordH -join ' ').Contains('; also needs action: SecretCapType </script>')) "report.docx: the key numbers should say Needs action and name the type as text, cut as long text is (found '$($wordH -join ' | ')')."

# ---- 10: one number reads the same in the page, the CSV file, the Word report and the deck
function Get-HtmlRowText {
    param([string]$Html, [string]$Marker, [int]$MinCells = 0)
    foreach ($m in [regex]::Matches($Html, '(?s)<tr>(.*?)</tr>')) {
        $cells = @([regex]::Matches($m.Groups[1].Value, '(?s)<t[dh][^>]*>(.*?)</t[dh]>') | ForEach-Object { [System.Net.WebUtility]::HtmlDecode(([regex]::Replace($_.Groups[1].Value, '<[^>]*>', '')).Trim()) })
        if ($cells.Count -gt 0 -and $cells.Count -ge $MinCells -and $cells[0] -eq $Marker) { return , $cells }
    }
    return $null
}
# Log: 30 MB used of 22 MB (8 MB over). File: 1,027 MB used of 1,024 MB (3 MB over, less than 0.01 GB). Database: 1,262,000 MB used of 1,126,400 MB.
Initialize-ReportState -Setup { Set-CapacityRoute @((New-CapacityType Database 1126400 1262000 NotAvailable), (New-CapacityType File 1024 1027 NotAvailable), (New-CapacityType Log 22 30 NotAvailable)) }
$dirQ = Join-Path $root 'one-number'
New-Item -ItemType Directory -Force -Path $dirQ | Out-Null
$htmlQ = [System.IO.File]::ReadAllText((Write-Report -Dir $dirQ -Started (Get-Date)))
$docxQ = Get-OfficeXml (Join-Path $dirQ 'report.docx')
$pptxQ = Get-OfficeXml (Join-Path $dirQ 'report.pptx')
$csvQ = @((Read-CsvCells (Join-Path $dirQ 'capacity.csv')).Rows | Where-Object { $_.Kind -eq 'Capacity type' })
$logCsv = @($csvQ | Where-Object CapacityType -eq 'Log')[0]
$fileCsv = @($csvQ | Where-Object CapacityType -eq 'File')[0]
$dbCsv = @($csvQ | Where-Object CapacityType -eq 'Database')[0]
$logHtml = Get-HtmlRowText $htmlQ 'Dataverse log' -MinCells 5
$logDocx = Get-OfficeRowText $docxQ 'Dataverse log' -MinCells 5
$logPptx = Get-OfficeRowText $pptxQ 'Dataverse log' -MinCells 5
Assert-That ($null -ne $logHtml -and $null -ne $logDocx -and $null -ne $logPptx -and $null -ne $logCsv) 'The Log row should be in the page, the Word report, the deck and capacity.csv.'
# 30 MB used, 22 MB total, 8 MB over: 0.03, 0.02 and 0.01 GB everywhere, never 0.0
Assert-That ($logHtml[2] -eq '0.03' -and [double]$logCsv.UsedGB -eq 0.03 -and $logDocx[2] -eq '0.03' -and $logPptx[1] -eq '0.03 GB') "30 MB used should read 0.03 GB in the page, the CSV, Word and the deck (found $($logHtml[2]), $($logCsv.UsedGB), $($logDocx[2]), $($logPptx[1]))."
Assert-That ($logHtml[3] -eq '0.02' -and [double]$logCsv.TotalGB -eq 0.02 -and $logDocx[3] -eq '0.02' -and $logPptx[2] -eq '0.02 GB') "22 MB total should read 0.02 GB everywhere (found $($logHtml[3]), $($logCsv.TotalGB), $($logDocx[3]), $($logPptx[2]))."
Assert-That ($logHtml[5] -eq '0.01' -and [double]$logCsv.OverGB -eq 0.01 -and $logDocx[5] -eq '0.01' -and $logPptx[4] -eq '0.01 GB') "An 8 MB overage should read 0.01 GB everywhere, never 0.0 next to Needs action (found $($logHtml[5]), $($logCsv.OverGB), $($logDocx[5]), $($logPptx[4]))."
$ledgerWord = Get-OfficeRowText $docxQ 'Highest Dataverse storage use (log)'
$ledgerHtml = @(Get-LedgerRowText $htmlQ 'Highest Dataverse storage use (log)')
Assert-That ($ledgerHtml.Count -eq 1 -and $ledgerHtml[0].Basis -like '0.03 GB of 0.02 GB used; 0.01 GB over.*' -and $null -ne $ledgerWord -and $ledgerWord[2] -like '0.03 GB of 0.02 GB used; 0.01 GB over.*') "The headline should give the same sizes in the page and in Word (found '$($ledgerHtml[0].Basis)' and '$($ledgerWord[2])')."
# 3 MB over is less than 0.01 GB: it is never printed as zero
$fileHtml = Get-HtmlRowText $htmlQ 'Dataverse file' -MinCells 5
$fileDocx = Get-OfficeRowText $docxQ 'Dataverse file' -MinCells 5
$filePptx = Get-OfficeRowText $pptxQ 'Dataverse file' -MinCells 5
Assert-That ($fileHtml[5] -eq '<0.01' -and $fileDocx[5] -eq '<0.01' -and $filePptx[4] -eq '<0.01 GB') "A 3 MB overage should read less than 0.01 GB in the page, Word and the deck, never 0 (found $($fileHtml[5]), $($fileDocx[5]), $($filePptx[4]))."
Assert-That ([double]$fileCsv.Over -eq 3 -and [double]$fileCsv.OverGB -gt 0 -and [double]$fileCsv.OverGB -lt 0.01) "capacity.csv should keep a 3 MB overage above zero in the GB column (found '$($fileCsv.OverGB)')."
# a size of 10 GB or more has one decimal in Word and the deck, the same as the headline; the page and the CSV keep two
$dbHtml = Get-HtmlRowText $htmlQ 'Dataverse database' -MinCells 5
$dbDocx = Get-OfficeRowText $docxQ 'Dataverse database' -MinCells 5
$dbPptx = Get-OfficeRowText $pptxQ 'Dataverse database' -MinCells 5
Assert-That ($dbDocx[2] -eq '1,232.4' -and $dbPptx[1] -eq '1,232.4 GB' -and [math]::Round([double]$dbHtml[2], 1) -eq 1232.4 -and [math]::Round([double]$dbCsv.UsedGB, 1) -eq 1232.4) "1,262,000 MB should be 1,232.4 GB in every file (found $($dbHtml[2]), $($dbCsv.UsedGB), $($dbDocx[2]), $($dbPptx[1]))."
Assert-That ($dbDocx[5] -eq '132.4' -and $dbPptx[4] -eq '132.4 GB') "135,600 MB over should be 132.4 GB in Word and the deck (found $($dbDocx[5]), $($dbPptx[4]))."

# ---- 11: a table that is cut says so, in the page, in Word and in the deck
function Get-XmlText {
    param([string]$Xml)
    return [System.Net.WebUtility]::HtmlDecode(([regex]::Replace(([regex]::Replace($Xml, '</(?:w:p|a:p)>', "`n")), '<[^>]*>', '')))
}
function Get-HtmlPlainText {
    param([string]$Html)
    return [System.Net.WebUtility]::HtmlDecode(([regex]::Replace(([regex]::Replace($Html, '<[^>]*>', ' ')), '\s+', ' ')))
}
# 110 environments, 9 capacity types (4 over their entitlement), 12 environments in the usage report, and 130 license SKUs, billing policies and spending policies.
$wide = {
    $envs = @{}
    for ($i = 1; $i -le 110; $i++) {
        $e = New-TestEnv $i "Wide environment $i" $(if ($i -le 20) { 'Production' } elseif ($i -le 90) { 'Sandbox' } else { 'Developer' })
        $envs[$e.Id] = $e
    }
    $script:EnvMap = $envs
    $one = {
        param($id, $alloc, $used, $pool)
        @{ entitlementId = $id; environmentId = 'x'; cleanupOpportunitySize = 1073741824; recommendationCount = 1
            entitlement = @{ unit = 'Count'; capacity = @{ allocated = @{ value = $alloc }; consumed = @{ value = $used; consumptionType = 'MonthToDate' }; availableQuantity = 0; status = 'WithinCapacity'; enforcementRules = @(@{ ruleType = 'PayGo'; enabled = $false }, @{ ruleType = 'TenantPool'; enabled = $pool }) } } }
    }
    Set-Route 'environments/[^/]+/entitlements' @(@{ Body = @(@(& $one 'MCSMessages' 0 10 $true) + @(1..44 | ForEach-Object { & $one ('Type{0:D2}' -f $_) 100 5 $false })) })
    $sources = @(1..35 | ForEach-Object { @{ capacitySubType = ('DatabaseAddOn{0:D2}' -f $_); capacityType = 'Database'; totalCapacity = 1024; maxNextLifecycleDate = '2027-06-30T00:00:00Z' } })
    Set-CapacityRoute @(
        @{ capacityType = 'Database'; capacityUnits = 'MB'; totalCapacity = 102400; consumption = @{ actual = 112640 }; status = 'NotAvailable'; capacityEntitlements = $sources }
        (New-CapacityType File 4096 1024), (New-CapacityType Log 2048 512), (New-CapacityType TrialDatabase 0 10), (New-CapacityType M365EnvironmentCount 10 4 Available Unit)
        (New-CapacityType FinOpsDatabase 1024 2048 NotAvailable), (New-CapacityType FinOpsFile 1024 2048 NotAvailable), (New-CapacityType ApiCallCount 1000 2000 NotAvailable Unit), (New-CapacityType CustomType 10 1 Available Unit))
    $creditRows = @(foreach ($i in 1..12) { foreach ($f in 1..8) { @{ EnvironmentID = ('e0000000-0000-4000-8000-{0:D12}' -f $i); EnvironmentName = "Wide environment $i"; EnvironmentType = 'Sandbox'; ResourceID = "r$i-$f"; ResourceName = "Bot $i"; ResourceType = 'Agent'; Product = 'Copilot Studio'; Feature = "Feature $f"; Channel = 'Teams'; LLMModel = 'GPT-4.1'; BilledCredits = (100 * $i + $f); NonBilledCredits = $f } } })
    Set-Route '/files/' @(@{ Bytes = (ConvertTo-GzipBytes ($creditRows | ConvertTo-Json -Depth 5 -Compress) -Bom) })
    Set-Route 'v1.0/subscribedSkus' @(@{ Body = @{ value = @(1..130 | ForEach-Object { @{ skuId = ('f2222222-0000-4000-8000-{0:D12}' -f $_); skuPartNumber = "SKU_$_"; capabilityStatus = 'Enabled'; appliesTo = 'User'; prepaidUnits = @{ enabled = 100; suspended = 0; warning = 0 }; consumedUnits = 50; servicePlans = @() } }) } })
    Set-Route 'licensing/billingPolicies\?' @(@{ Body = @{ value = @(1..130 | ForEach-Object { @{ id = ('b2222222-2222-4222-8222-{0:D12}' -f $_); name = "Billing policy $_"; status = $(if ($_ % 2) { 'Enabled' } else { 'Disabled' }); location = 'unitedstates'; lastModifiedOn = '2026-11-20T10:00:00Z'; billingInstrument = @{ subscriptionId = 'a2222222-2222-4222-8222-000000000009'; resourceGroup = 'rg-wide' } } }) } })
    Set-Route 'billingPolicies/[^/]+/environments' @(@{ Body = @{ value = @(@{ billingPolicyId = 'x'; environmentId = 'e0000000-0000-4000-8000-000000000001' }, @{ billingPolicyId = 'x'; environmentId = 'e0000000-0000-4000-8000-000000000002' }) } })
    Set-Route 'beta/copilot/costManagement/spendingPolicies$' @(@{ Body = @{ value = @(1..130 | ForEach-Object { @{ id = "sp$_"; displayName = "Spending policy $_"; status = 'disabled'; '@odata.type' = '#microsoft.graph.allUsersSpendingPolicy'; billingMethods = 'payAsYouGo'; periodLimit = @{ '@odata.type' = '#microsoft.graph.copilotUnlimitedQuantity' }; perUserLimit = @{ '@odata.type' = '#microsoft.graph.copilotUnlimitedQuantity' }; lastModifiedDateTime = '2026-01-02T08:00:00Z' } }) } })
}
Initialize-ReportState -Setup $wide
Assert-That ($script:StepErrors.Count -eq 0) "No collection step should fail on the wide tenant (found: $($script:StepErrors -join ' | '))."
$mw = Get-SpendModel
$nU = @($mw.Entitlement.Unbounded).Count
$nL = @($mw.Billing.Link).Count
Assert-That ($nU -eq 90 -and $mw.Entitlement.CleanupEnvironments -eq 110 -and @($mw.Entitlement.Credit).Count -eq 110 -and @($mw.Entitlement.Other).Count -eq 44 -and @($mw.Capacity.Row).Count -eq 9 -and @($mw.Capacity.Source).Count -eq 35 -and @($mw.Licenses.Row).Count -eq 130 -and @($mw.Billing.Row).Count -eq 130 -and $nL -gt 100 -and @($mw.Policies.Row).Count -eq 130 -and @($mw.Credits.Dimension['Environment']).Count -eq 12 -and @($mw.Credits.Dimension['Feature']).Count -eq 8) "The wide tenant should have the sizes the checks below rely on (found $nU unbounded, $($mw.Entitlement.CleanupEnvironments) reclaimable, $(@($mw.Entitlement.Credit).Count) credit rows, $(@($mw.Entitlement.Other).Count) other types, $(@($mw.Capacity.Row).Count) capacity types, $(@($mw.Capacity.Source).Count) sources, $(@($mw.Licenses.Row).Count) SKUs, $(@($mw.Billing.Row).Count) billing policies, $nL links, $(@($mw.Policies.Row).Count) spending policies)."
$dirW = Join-Path $root 'wide'
New-Item -ItemType Directory -Force -Path $dirW | Out-Null
$htmlW = Get-HtmlPlainText ([System.IO.File]::ReadAllText((Write-Report -Dir $dirW -Started (Get-Date))))
$docxW = Get-XmlText (Get-OfficeXml (Join-Path $dirW 'report.docx'))
$pptxW = Get-XmlText (Get-OfficeXml (Join-Path $dirW 'report.pptx'))
$entFile = 'environment-entitlements.csv'
$cutHtml = @(
    @{ What = 'the environments that draw on the tenant pool'; Text = "Showing 25 of $nU environments. The rows behind them are in $entFile." }
    @{ What = 'the reclaimable storage'; Text = "Showing 10 of 110 environments. The rows behind them are in $entFile." }
    @{ What = 'the credit entitlements'; Text = "Showing 100 of 110 rows. Every row is in $entFile." }
    @{ What = 'the spending policies'; Text = 'Showing 100 of 130 policies.' }
    @{ What = 'the billing policies'; Text = 'Showing 100 of 130 policies. The rows behind them are in billing-policies.csv.' }
    @{ What = 'the linked environments'; Text = "Showing 100 of $nL rows. Every row is in billing-policies.csv." }
    @{ What = 'the license SKUs'; Text = 'Showing 100 of 130 rows. Every row is in licenses.csv.' }
    @{ What = 'the credits by environment'; Text = 'Showing the top 10 of 12. The rest are in credit-consumption.csv.' }
)
foreach ($c in $cutHtml) { Assert-That ($htmlW.Contains($c.Text)) "report.html: the table of $($c.What) is cut and should say '$($c.Text)'." }
$cutDocx = @(
    @{ What = 'the environments that draw on the tenant pool'; Text = "Showing 25 of $nU environments. The rows behind them are in $entFile." }
    @{ What = 'the reclaimable storage'; Text = "Showing 10 of 110 environments. The rows behind them are in $entFile." }
    @{ What = 'the credit entitlements'; Text = "Showing 40 of 110 rows. Every row is in $entFile." }
    @{ What = 'where each capacity total comes from'; Text = 'Showing 30 of 35 rows. Every row is in capacity.csv.' }
    @{ What = 'the other entitlement types'; Text = "Showing 40 of 44 entitlement types. The rows behind them are in $entFile." }
    @{ What = 'the spending policies'; Text = 'Showing 40 of 130 policies.' }
    @{ What = 'the billing policies'; Text = 'Showing 40 of 130 policies. The rows behind them are in billing-policies.csv.' }
    @{ What = 'the linked environments'; Text = "Showing 40 of $nL rows. Every row is in billing-policies.csv." }
    @{ What = 'the license SKUs'; Text = 'Showing 40 of 130 rows. Every row is in licenses.csv.' }
    @{ What = 'the credits by environment'; Text = 'Showing the top 10 of 12. The rest are in credit-consumption.csv.' }
)
foreach ($c in $cutDocx) { Assert-That ($docxW.Contains($c.Text)) "report.docx: the table of $($c.What) is cut and should say '$($c.Text)'." }
Assert-That ($pptxW.Contains('Showing 6 of 9 capacity types; all are in capacity.csv.')) 'report.pptx: the capacity table shows 6 of 9 types and should say so, whatever the length of the note above it.'
Assert-That ($pptxW -match 'Credits by environment \(top 5 of 12\)' -and $pptxW -match 'Credits by feature \(top 5 of 8\)' -and ([regex]::Matches($pptxW, 'every row is in credit-consumption\.csv', 'IgnoreCase')).Count -ge 2) 'report.pptx: each credit table that is cut should say how many of how many it shows and name the file with the rest.'
# a type that needs action is never left out silently
$ledgerW = @(Get-LedgerRowText ([System.IO.File]::ReadAllText((Join-Path $dirW 'report.html'))) 'Highest Dataverse storage use (database)')
Assert-That ($ledgerW.Count -eq 1 -and $ledgerW[0].Basis -match 'Needs action: Finance and operations database \(1\.00 GB over\); Finance and operations file \(1\.00 GB over\) and 1 more\.') "The headline names two other types that need action and says how many more (found '$($ledgerW[0].Basis)')."
Assert-That ($htmlW.Contains('1 more capacity type is above its entitlement') -and $docxW.Contains('1 more capacity type is above its entitlement')) 'A third callout about a type over its entitlement is cut at three: the page and Word say how many more there are.'
# every cut in the Spend functions is on the list above
$tokens = $null; $parseErrors = $null
$ast = [System.Management.Automation.Language.Parser]::ParseFile($ScriptPath, [ref]$tokens, [ref]$parseErrors)
$cuts = New-Object System.Collections.Generic.List[string]
foreach ($f in @($ast.FindAll({ param($n) $n -is [System.Management.Automation.Language.FunctionDefinitionAst] -and $n.Name -match '^(Get-HtmlSpend|Get-DocxSpend|Add-PptxSpend|Get-SpendCallout|Get-SpendLedger|Get-SpendCapacityHeadline)' }, $true))) {
    foreach ($cmd in @($f.Body.FindAll({ param($n) $n -is [System.Management.Automation.Language.CommandAst] -and $n.GetCommandName() -eq 'Select-Object' }, $true))) {
        for ($i = 0; $i -lt $cmd.CommandElements.Count - 1; $i++) {
            $el = $cmd.CommandElements[$i]
            if ($el -is [System.Management.Automation.Language.CommandParameterAst] -and $el.ParameterName -eq 'First' -and $cmd.CommandElements[$i + 1].Extent.Text -ne '1') { $cuts.Add("$($f.Name):$($cmd.CommandElements[$i + 1].Extent.Text)") }
        }
    }
}
$expectedCuts = @(
    'Add-PptxSpendSlide:5', 'Add-PptxSpendSlide:6', 'Add-PptxSpendSlide:6', 'Get-DocxSpendBilling:40', 'Get-DocxSpendBilling:40', 'Get-DocxSpendCapacity:10', 'Get-DocxSpendCapacity:30',
    'Get-DocxSpendCredit:$limit', 'Get-DocxSpendCredit:40', 'Get-DocxSpendEnvironment:25', 'Get-DocxSpendEnvironment:40', 'Get-DocxSpendEnvironment:40', 'Get-DocxSpendLicense:40',
    'Get-HtmlSpendBilling:100', 'Get-HtmlSpendBilling:100', 'Get-HtmlSpendCapacity:10', 'Get-HtmlSpendCredit:100', 'Get-HtmlSpendCreditTable:10', 'Get-HtmlSpendEnvironment:100',
    'Get-HtmlSpendEnvironment:25', 'Get-HtmlSpendLicense:100', 'Get-SpendCallout:3', 'Get-SpendCallout:3', 'Get-SpendCapacityHeadline:2'
) | Sort-Object
Assert-That ((@($cuts | Sort-Object) -join ' ') -ceq ($expectedCuts -join ' ')) "Every Select-Object -First in the Spend functions is a cut that says so; a new one needs a note and a line in this list (found: $((@($cuts | Sort-Object)) -join ', '))."

# ---- 12: one of a thing is written in the singular
$one = {
    $e = New-TestEnv 1 'Only environment' 'Production'
    $script:EnvMap = @{ $e.Id = $e }
    Set-Route 'environments/[^/]+/entitlements' @(@{ Body = @(@{ entitlementId = 'AI'; environmentId = 'x'; entitlement = @{ unit = 'Count'; capacity = @{ allocated = @{ value = 500 }; consumed = @{ value = 120 }; status = 'WithinCapacity' } } }) })
    Set-CapacityRoute @((New-CapacityType Database 102400 51200))
    Set-Route 'v1.0/subscribedSkus' @(@{ Body = @{ value = @(@{ skuId = 'f3333333-0000-4000-8000-000000000001'; skuPartNumber = 'ONLY_SKU'; capabilityStatus = 'Enabled'; appliesTo = 'User'; prepaidUnits = @{ enabled = 10; suspended = 0; warning = 0 }; consumedUnits = 3; servicePlans = @() }) } })
    Set-Route 'licensing/billingPolicies\?' @(@{ Body = @{ value = @(@{ id = 'b3333333-3333-4333-8333-000000000001'; name = 'Only billing policy'; status = 'Enabled'; location = 'unitedstates'; lastModifiedOn = '2026-11-20T10:00:00Z'; billingInstrument = @{ subscriptionId = 'a3333333-3333-4333-8333-000000000009'; resourceGroup = 'rg-one' } }) } })
    Set-Route 'billingPolicies/[^/]+/environments' @(@{ Body = @{ value = @(@{ billingPolicyId = 'x'; environmentId = 'e0000000-0000-4000-8000-000000000001' }) } })
    Set-Route 'beta/copilot/costManagement/spendingPolicies$' @(@{ Body = @{ value = @(@{ id = 'sp1'; displayName = 'Only spending policy'; status = 'disabled'; '@odata.type' = '#microsoft.graph.allUsersSpendingPolicy'; billingMethods = 'payAsYouGo'; periodLimit = @{ '@odata.type' = '#microsoft.graph.copilotUnlimitedQuantity' }; perUserLimit = @{ '@odata.type' = '#microsoft.graph.copilotUnlimitedQuantity' }; lastModifiedDateTime = '2026-01-02T08:00:00Z' }) } })
    Set-Route 'licensing/entitlements/MCSMessages/resources' @(@{ Body = @{ value = @(
                    @{ resourceId = 'c0000000-0000-4000-8000-000000000001'; environmentId = 'e0000000-0000-4000-8000-000000000001'; unit = 'Credits'; consumed = 12; metadata = @{ Feature = 'Answers'; ProductName = 'Copilot Studio' } }
                    @{ resourceId = 'c0000000-0000-4000-8000-000000000002'; environmentId = 'e0000000-0000-4000-8000-000000000001'; unit = 'Credits'; metadata = @{ Feature = 'Answers'; ProductName = 'Copilot Studio' } }) } })
}
Initialize-ReportState -Setup $one
$ms = Get-SpendModel
$ovRow = @($ms.Ledger[1].Rows)[0]
Assert-That ($ms.Entitlement.Read -eq 1 -and @($ms.Entitlement.Credit).Count -eq 0 -and $ovRow.Basis -ceq 'The environment read returned no Copilot credit entitlement, so overage cannot be worked out.') "One environment with no credit entitlement should not read 'None of the 1 environments' (found '$($ovRow.Basis)')."
$seatRow = @($ms.Ledger[2].Rows)[0]
Assert-That ($seatRow.Basis -ceq 'The license SKU in the tenant does not include Microsoft 365 Copilot.') "One license SKU without Copilot should read in the singular (found '$($seatRow.Basis)')."
$credRead = @($ms.Read | Where-Object { $_.Source -eq 'Copilot credit consumption' })[0]
Assert-That ($credRead.Detail -match ' 1 row had no number and was not added\.') "One report row with no number should read '1 row had no number and was not added' (found '$($credRead.Detail)')."
$dirS = Join-Path $root 'singular'
New-Item -ItemType Directory -Force -Path $dirS | Out-Null
$null = Write-Report -Dir $dirS -Started (Get-Date)
$htmlS = Get-HtmlPlainText (Get-HtmlSpend @{ Spend = $ms })
$docxS = Get-XmlText (Get-DocxSpend @{ Spend = $ms })
# the text of the two Spend slides of the deck
$pptxS = ''
$zip = [System.IO.Compression.ZipFile]::OpenRead((Join-Path $dirS 'report.pptx'))
try {
    foreach ($entry in @($zip.Entries | Where-Object { $_.FullName -match '^ppt/slides/slide\d+\.xml$' })) {
        $sr = New-Object System.IO.StreamReader($entry.Open(), [System.Text.Encoding]::UTF8)
        $xml = $sr.ReadToEnd(); $sr.Dispose()
        if ($xml.Contains('<a:t>Spend and capacity</a:t>') -or $xml.Contains('<a:t>Credits, seats and billing</a:t>')) { $pptxS += (Get-XmlText $xml) + "`n" }
    }
}
finally { $zip.Dispose() }
Assert-That ($htmlS.Contains('The environment read returned no Copilot credit entitlement.') -and $docxS.Contains('The environment read returned no Copilot credit entitlement.')) 'The page and Word should say that the one environment read returned no Copilot credit entitlement.'
Assert-That ($pptxS.Contains('The license SKU does not include it.')) 'The deck should say that the one license SKU does not include Microsoft 365 Copilot.'
$plural = '(?<![\d.,])1 (?:[a-z-]+ ){0,2}(?:environments|rows|policies|types|SKUs|links|subscriptions|licenses|items)\b|None of the 1 '
foreach ($pair in @(@('the page', $htmlS), @('the Word section', $docxS), @('the slides', $pptxS))) {
    $hit = [regex]::Matches($pair[1], $plural) | ForEach-Object { $_.Value }
    Assert-That (@($hit).Count -eq 0) "In $($pair[0]) a count of one should be followed by a singular noun (found: $((@($hit) | Select-Object -First 3) -join ' | '))."
}
Assert-That ($htmlS.Length -gt 3000 -and $docxS.Length -gt 1500 -and $pptxS.Length -gt 500) 'The sweep above should have read the whole page, the Word section and both slides.'
# every environment refused, a single one
Initialize-Scenario
$e1 = New-TestEnv 1 'Only environment' 'Production'
$script:EnvMap = @{ $e1.Id = $e1 }
Set-Route 'environments/[^/]+/entitlements' @(@{ Status = 403; Reason = 'Forbidden' })
Invoke-Collect
$m1 = Get-SpendModel
Assert-That ($m1.Entitlement.State -eq 'Not read' -and $m1.Entitlement.Reason -ceq 'The environment did not answer (HTTP 403 x1).') "One environment that refused should read 'The environment did not answer (HTTP 403 x1).' (found '$($m1.Entitlement.Reason)')."
# one of two refused
Initialize-Scenario
$e1 = New-TestEnv 1 'First environment' 'Production'
$e2 = New-TestEnv 2 'Second environment' 'Production'
$script:EnvMap = @{ $e1.Id = $e1; $e2.Id = $e2 }
Set-Route 'environments/[^/]+/entitlements' @(@{ Body = @() })
Set-Route 'environments/e0000000-0000-4000-8000-000000000002/entitlements' @(@{ Status = 403; Reason = 'Forbidden' })
Invoke-Collect
$m2 = Get-SpendModel
$callout = @($m2.Callouts | Where-Object { $_.Title -eq 'Some environments did not answer.' })
Assert-That ($callout.Count -eq 1 -and $callout[0].Text -match '^1 of the 2 environments scanned did not return its entitlements, so it is not in the environment counts\.') "One environment of two that refused should read in the singular (found '$($callout[0].Text)')."
# one enabled policy whose details were not read
$script:Spend.Policy = [pscustomobject]@{ Rows = @(); Truncated = $false; Enabled = 1; Read = 0 }
Assert-That ((Get-SpendPolicyModel).Note -match 'read for only 0 of 1 enabled policy\b') "One enabled policy that was not read should be counted in the singular (found '$((Get-SpendPolicyModel).Note)')."

# ---- 13: a large tenant: thousands of environments with entitlement rows, and a credit usage report of tens of thousands of rows
$envCount = if ($Full) { 5000 } else { 2000 }
$reportRows = if ($Full) { 200000 } else { 40000 }
$types = @('MCSMessages', 'AI', 'ApiCalls', 'PortalViews', 'PortalLogins', 'PowerPlatformRequests', 'DataverseDatabase', 'DataverseFile', 'DataverseLog', 'FlowRuns', 'AIBuilder', 'Dynamics365', 'ChatbotSessions', 'CopilotMessages', 'FormsPro', 'Governance', 'Insights', 'MailboxSize', 'OnPremGateway', 'PowerBIEmbedded', 'PowerFx', 'ProcessMining', 'Robots', 'Triggers', 'Webhooks')
$sw = [System.Diagnostics.Stopwatch]::StartNew()
Initialize-ReportState
$script:Spend.Entitlement = $null
$te = New-Object System.Collections.ArrayList
for ($i = 1; $i -le $envCount; $i++) {
    $e = [pscustomobject]@{ Id = ('b0000000-0000-4000-8000-{0:D12}' -f $i); Name = "Big environment $i"; Type = @('Production', 'Sandbox', 'Developer', 'Trial')[$i % 4] }
    $list = @(for ($k = 0; $k -lt $types.Count; $k++) {
            [pscustomobject]@{
                entitlementId = $types[$k]; environmentId = $e.Id; cleanupOpportunitySize = $(if ($k -eq 0) { 1048576 * ($i % 100) } else { 0 }); recommendationCount = 1
                entitlement = [pscustomobject]@{ unit = 'Count'; capacity = [pscustomobject]@{ allocated = [pscustomobject]@{ value = 100 }; consumed = [pscustomobject]@{ value = (($i + $k) % 150); consumptionType = 'MonthToDate' }; availableQuantity = 0
                        status = $(if ((($i + $k) % 17) -eq 0) { 'Overage' } else { 'WithinCapacity' }); enforcementRules = @([pscustomobject]@{ ruleType = 'PayGo'; enabled = ((($i + $k) % 5) -eq 0) }, [pscustomobject]@{ ruleType = 'TenantPool'; enabled = ((($i + $k) % 3) -eq 0) }) } }
            }
        })
    Save-SpendEntitlement -Environment $e -Row $list
}
Complete-SpendEntitlement -Total $envCount -Scanned $envCount
$tSave = $sw.Elapsed.TotalSeconds
$expectBilled = 0.0; $expectFree = 0.0
$jb = New-Object System.Text.StringBuilder
[void]$jb.Append('[')
for ($i = 0; $i -lt $reportRows; $i++) {
    $bl = ($i % 7) * 1.5; $fr = ($i % 5)
    $expectBilled += $bl; $expectFree += $fr
    if ($i -gt 0) { [void]$jb.Append(',') }
    [void]$jb.Append('{"EnvironmentID":"b0000000-0000-4000-8000-').Append(('{0:D12}' -f (($i % $envCount) + 1))).Append('","EnvironmentName":"Big environment ').Append((($i % $envCount) + 1)).Append('","ResourceID":"r').Append($i).Append('","Product":"Product ').Append($i % 6).Append('","Feature":"Feature ').Append($i % 40).Append('","Channel":"Channel ').Append($i % 9).Append('","LLMModel":"Model ').Append($i % 5).Append('","ResourceType":"Agent","BilledCredits":').Append($bl.ToString([System.Globalization.CultureInfo]::InvariantCulture)).Append(',"NonBilledCredits":').Append($fr).Append('}')
}
[void]$jb.Append(']')
$bigBytes = ConvertTo-GzipBytes $jb.ToString() -Bom
Set-Route '/files/' @(@{ Bytes = $bigBytes })
$script:Spend.CreditReport = $null
$sw.Restart()
$rep = Get-CopilotCreditReport -Days 29 6>$null
$tReport = $sw.Elapsed.TotalSeconds
$cr = $script:Spend.CreditReport
Assert-That ($rep.Ok -and $null -ne $cr -and $cr.Rows -eq $reportRows -and [math]::Abs($cr.Billed - $expectBilled) -lt 0.5 -and [math]::Abs($cr.NotBilled - $expectFree) -lt 0.5) "Large report: $reportRows rows should be totaled exactly (billed $([math]::Round($expectBilled, 1)), not billed $expectFree; found $($cr.Rows) rows, $($cr.Billed), $($cr.NotBilled))."
Assert-That ($cr.Dimension['Environment'].Count -eq $envCount -and $cr.Dimension['Feature'].Count -eq 40 -and $cr.Dimension['Channel'].Count -eq 9) 'Large report: every environment and every distinct feature and channel should be kept.'
Assert-That ($tReport -lt $(if ($Full) { 600 } else { 240 })) "Large report: reading the usage report should take under $(if ($Full) { 600 } else { 240 }) seconds (took $([int]$tReport))."
$sw.Restart()
$m = Get-SpendModel
$tModel = $sw.Elapsed.TotalSeconds
Assert-That ($m.Entitlement.Read -eq $envCount -and @($m.Entitlement.Row).Count -eq $envCount * $types.Count -and @($m.Entitlement.Credit).Count -eq $envCount -and $m.Credits.Rows -eq $reportRows) 'Large tenant: every environment and every entitlement row should be in the model.'
Assert-That ($tModel -lt 120) "Large tenant: the model should build in under 120 seconds (took $([int]$tModel))."
$bigDir = Join-Path $root 'big'
New-Item -ItemType Directory -Force -Path $bigDir | Out-Null
$sw.Restart()
$all = @(Export-SpendFile -Dir $bigDir -Model $m)
$tCsv = $sw.Elapsed.TotalSeconds
$lines = 0; foreach ($l in [System.IO.File]::ReadLines((Join-Path $bigDir 'environment-entitlements.csv'))) { $lines++ }
Assert-That ($lines -eq $envCount * $types.Count + 1) "Large tenant: environment-entitlements.csv should have every row ($($envCount * $types.Count) plus the header; found $lines lines)."
Assert-That ($tCsv -lt 240) "Large tenant: the CSV files should be written in under 240 seconds (took $([int]$tCsv))."
Assert-That ((Get-Item -LiteralPath (Join-Path $bigDir 'credit-consumption.csv')).Length -lt 2MB) 'Large tenant: the credit file is the totals by dimension, not the report rows.'
$sw.Restart()
$bigHtml = Get-HtmlSpend @{ Spend = $m }
$tHtml = $sw.Elapsed.TotalSeconds
$sizeMb = [Math]::Round($bigHtml.Length / 1MB, 2)
Assert-That ($bigHtml.Length -lt 4MB -and $tHtml -lt 120) "Large tenant: the page should stay under 4 MB and build in under 120 seconds (it is $sizeMb MB and took $([int]$tHtml) s)."
Assert-That ($bigHtml -match "Showing 100 of $envCount rows" -and $bigHtml -match 'Every row is in environment-entitlements\.csv') 'Large tenant: a table that shows part of its rows says so and names the file that has all of them.'
$bigRoot = Join-Path $root 'big-report'
New-Item -ItemType Directory -Force -Path $bigRoot | Out-Null
$sw.Restart()
$null = Write-Report -Dir $bigRoot -Started (Get-Date)
$tAll = $sw.Elapsed.TotalSeconds
Assert-That ((Test-Path (Join-Path $bigRoot 'report.html')) -and (Test-Path (Join-Path $bigRoot 'report.docx')) -and (Test-Path (Join-Path $bigRoot 'report.pptx')) -and (Get-Item (Join-Path $bigRoot 'report.docx')).Length -lt 6MB -and (Get-Item (Join-Path $bigRoot 'report.pptx')).Length -lt 3MB) 'Large tenant: the HTML report, the Word report and the deck should be written and stay small.'
Assert-That ($tAll -lt 360) "Large tenant: the whole report should be written in under 360 seconds (took $([int]$tAll))."
Write-Host ("  Large tenant ({0} environments, {1} entitlement rows, {2} credit report rows): store {3:N1} s, report read {4:N1} s, model {5:N1} s, page {6:N1} s ({7} MB), CSV {8:N1} s, whole report {9:N1} s." -f $envCount, ($envCount * $types.Count), $reportRows, $tSave, $tReport, $tModel, $tHtml, $sizeMb, $tCsv, $tAll)

if (-not $KeepReportPath -and $root -and (Test-Path -LiteralPath $root)) { Remove-Item -LiteralPath $root -Recurse -Force -ErrorAction SilentlyContinue }
if ($failures.Count -gt 0) {
    Write-Host "FAILED: $($failures.Count) of $checks check(s)." -ForegroundColor Red
    foreach ($f in $failures) { Write-Host "  - $f" -ForegroundColor Red }
    exit 1
}
Write-Host "OK: $checks check(s) passed." -ForegroundColor Green
