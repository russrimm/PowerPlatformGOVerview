<#
.SYNOPSIS
    A small, deterministic mock tenant for tools\Test-EndToEnd.ps1. Nothing here leaves the machine.
.DESCRIPTION
    Dot-source this file in a PowerShell process, then call Invoke-E2ERun. It defines global functions that shadow Invoke-RestMethod, Invoke-WebRequest, Start-Sleep and
    Start-Process, so the real Invoke-PPCSReview.ps1 runs unchanged (the real sign-in code, Invoke-Api, every check, Write-Report and the exit code gate) but talks to a
    made-up tenant, "Fabrikam Test Tenant". The tenant has four environments, three agents, four apps, three flows, a Power Pages site, an Advisor recommendation that
    answers HTTP 400 "does not support resource listing", a disabled owner and a few gaps, so every run has the same findings whatever the date (ages are relative to now)
    and no random numbers are used. Any path without a handler answers with an empty list. PPCS_E2E_SCENARIO=denied makes every service call answer HTTP 403.
    This file is a helper of Test-EndToEnd.ps1 and Test-Checkpoint.ps1, which start a PowerShell 7 process that dot-sources it. It is not a test, so it has no #requires line.
.EXAMPLE
    . .\tools\EndToEndMock.ps1; Invoke-E2ERun -Script .\Invoke-PPCSReview.ps1 -ArgumentJson '{"OutputPath":"C:\\Temp\\e2e"}'
#>
$ErrorActionPreference = 'Stop'

if (-not ('E2EHttpException' -as [type])) {
    Add-Type -TypeDefinition @'
public class E2EResponse { public int StatusCode; public System.Collections.Hashtable Headers; }
public class E2EHttpException : System.Exception {
    public E2EResponse Response;
    public E2EHttpException(int code) : base("HTTP " + code) {
        Response = new E2EResponse();
        Response.StatusCode = code;
        Response.Headers = new System.Collections.Hashtable();
    }
}
'@
}

function global:New-E2EGuid {
    param([string]$Name)
    $md5 = [System.Security.Cryptography.MD5]::Create()
    try { return ([guid][byte[]]$md5.ComputeHash([Text.Encoding]::UTF8.GetBytes("e2e-$Name"))).ToString() } finally { $md5.Dispose() }
}
function global:Get-E2EAgo {
    param([double]$Days)
    # Relative to noon UTC today, not to the minute: two processes started on the same day (a run and its resume) read the same dates.
    [datetime]::UtcNow.Date.AddHours(12).AddDays(-$Days).ToString("yyyy-MM-dd'T'HH:mm:ss'Z'")
}
function global:ConvertTo-E2EBase64Url {
    param([string]$Text)
    [Convert]::ToBase64String([Text.Encoding]::UTF8.GetBytes($Text)).TrimEnd('=').Replace('+', '-').Replace('/', '_')
}

# ---- the tenant: every name, address and ID that must not survive -Redact contains "Fabrikam", "Avery", "Blake" or "Casey", or is a GUID made here.
$global:E2E = [ordered]@{
    Scenario = $(if ($env:PPCS_E2E_SCENARIO) { $env:PPCS_E2E_SCENARIO } else { 'standard' })
    TenantGuid = (New-E2EGuid ('tenant' + $env:PPCS_E2E_TENANT))
    Calls = 0
    # A group and a service principal that Microsoft Graph names for the Power Platform role assignments (getByIds answers users and these two).
    Directory = @(
        [ordered]@{ Id = (New-E2EGuid 'fabrikam-platform-admins'); Type = '#microsoft.graph.group'; Name = 'Fabrikam Platform Admins' }
        [ordered]@{ Id = (New-E2EGuid 'fabrikam-deploy-pipeline'); Type = '#microsoft.graph.servicePrincipal'; Name = 'Fabrikam Deploy Pipeline' }
    )
}
$global:E2EUsers = @(
    [ordered]@{ Id = (New-E2EGuid 'avery'); Name = 'Avery Nguyen'; Upn = 'avery.nguyen@fabrikam.example'; Enabled = $true }
    [ordered]@{ Id = (New-E2EGuid 'blake'); Name = 'Blake Ortiz'; Upn = 'blake.ortiz@fabrikam.example'; Enabled = $true }
    [ordered]@{ Id = (New-E2EGuid 'casey'); Name = 'Casey Former'; Upn = 'casey.former@fabrikam.example'; Enabled = $false }
)
$global:E2EEnvs = @(
    [ordered]@{ Key = 'def'; Id = (New-E2EGuid 'env-def'); Name = 'Fabrikam (default)'; Type = 'Default'; Managed = $false; Age = 700; Url = ''; Creator = 'avery' }
    [ordered]@{ Key = 'prod'; Id = (New-E2EGuid 'env-prod'); Name = 'Fabrikam Production'; Type = 'Production'; Managed = $true; Age = 400; Url = 'https://fabrikam-prod.crm.dynamics.com'; Creator = 'avery' }
    [ordered]@{ Key = 'sbx'; Id = (New-E2EGuid 'env-sbx'); Name = 'Fabrikam Sandbox'; Type = 'Sandbox'; Managed = $false; Age = 200; Url = 'https://fabrikam-sbx.crm.dynamics.com'; Creator = 'blake' }
    [ordered]@{ Key = 'dev'; Id = (New-E2EGuid 'env-dev'); Name = "Avery Nguyen's environment"; Type = 'Developer'; Managed = $false; Age = 45; Url = ''; Creator = 'avery' }
)
# Every GUID the mock hands out, so a test can check that -Redact removed them.
function global:Get-E2EIdentifierJson {
    $ids = @($global:E2EEnvs | ForEach-Object { $_.Id }) + @($global:E2EUsers | ForEach-Object { $_.Id }) + @($E2E.Directory | ForEach-Object { $_.Id }) + $global:E2E.TenantGuid + @('def', 'prod', 'sbx', 'dev' | ForEach-Object { New-E2EGuid ('dv-' + $_) })
    $ids | ConvertTo-Json -Compress
}
function global:Get-E2EEnv { param([string]$Key) $global:E2EEnvs | Where-Object { $_.Key -eq $Key } | Select-Object -First 1 }
function global:Get-E2EUser { param([string]$Key) $global:E2EUsers | Where-Object { $_.Id -eq (New-E2EGuid $Key) } | Select-Object -First 1 }

function global:Get-E2EResourceRows {
    param([string]$Types)
    $rows = @()
    if ($Types -match 'powerplatform/environments') {
        foreach ($e in $global:E2EEnvs) {
            $rows += [ordered]@{ name = $e.Id; type = 'microsoft.powerplatform/environments'; location = 'unitedstates'; properties = [ordered]@{
                    displayName = $e.Name; environmentType = $e.Type; isManaged = $e.Managed; createdAt = (Get-E2EAgo $e.Age); lastModifiedAt = (Get-E2EAgo 5) } }
        }
    }
    elseif ($Types -match 'copilotstudio/agents') {
        $agents = @(
            @{ n = 'Fabrikam HR Helpdesk'; e = 'prod'; o = 'avery'; auth = 'None'; ch = @('Microsoft Teams', 'Custom website'); pub = 10; cr = 120; tenant = $true }
            @{ n = 'Fabrikam Facilities Bot'; e = 'sbx'; o = 'blake'; auth = 'Microsoft'; ch = @('Microsoft Teams'); pub = 0; cr = 70; tenant = $false }
            @{ n = 'Fabrikam Finance Assistant'; e = 'prod'; o = 'blake'; auth = 'Microsoft'; ch = @('Microsoft Teams'); pub = 40; cr = 300; tenant = $false }
        )
        foreach ($a in $agents) {
            $env = Get-E2EEnv $a.e
            $rows += [ordered]@{ name = (New-E2EGuid ('agent-' + $a.n)); type = 'microsoft.copilotstudio/agents'; properties = [ordered]@{
                    displayName = $a.n; environmentId = $env.Id; ownerId = (New-E2EGuid $a.o); createdIn = 'Copilot Studio'; harness = 'classic'; orchestration = 'classic'
                    authentication = $a.auth; channels = $a.ch; lastPublishedAt = $(if ($a.pub -gt 0) { Get-E2EAgo $a.pub } else { $null }); createdAt = (Get-E2EAgo $a.cr)
                    sharedWithViewers = [ordered]@{ userCount = 3; groupCount = 0; entireTenant = $a.tenant }; sharedWithEditors = [ordered]@{ userCount = 1; groupCount = 0 }
                    isWebSearchEnabledForKnowledge = $false; isQuarantined = $false; isManaged = ($a.e -eq 'prod'); powerPlatformConnectors = @() } }
        }
    }
    elseif ($Types -match 'canvasapps') {
        $apps = @(
            @{ n = 'Fabrikam Timesheet'; e = 'prod'; o = 'avery'; mod = 12; cr = 300; c = @('shared_sharepointonline') }
            @{ n = 'Fabrikam Inspection Checklist'; e = 'prod'; o = 'blake'; mod = 500; cr = 600; c = @('shared_sql') }
            @{ n = 'Fabrikam Expense Tracker'; e = 'def'; o = 'casey'; mod = 40; cr = 200; c = @('shared_sharepointonline', 'shared_gmail') }
            @{ n = 'Fabrikam Visitor Sign-in'; e = 'sbx'; o = 'avery'; mod = 3; cr = 25; c = @('shared_dropbox') }
        )
        foreach ($a in $apps) {
            $rows += [ordered]@{ name = (New-E2EGuid ('app-' + $a.n)); type = 'microsoft.powerapps/canvasapps'; properties = [ordered]@{
                    displayName = $a.n; environmentId = (Get-E2EEnv $a.e).Id; ownerId = (New-E2EGuid $a.o); createdAt = (Get-E2EAgo $a.cr); lastModifiedAt = (Get-E2EAgo $a.mod)
                    isQuarantined = $false; subType = $null; powerPlatformConnectors = @($a.c | ForEach-Object { [ordered]@{ connectorId = $_ } }) } }
        }
    }
    elseif ($Types -match 'cloudflows') {
        $flows = @(
            @{ n = 'Fabrikam Weekly digest'; e = 'prod'; o = 'blake'; trigger = 'Recurrence'; c = @('shared_office365') }
            @{ n = 'Fabrikam Intake webhook'; e = 'prod'; o = 'avery'; trigger = 'Request'; c = @('shared_sharepointonline') }
            @{ n = 'Fabrikam Copilot skill'; e = 'sbx'; o = 'blake'; trigger = [ordered]@{ type = 'Request'; kind = 'Skills' }; c = @('shared_sql') }
        )
        foreach ($f in $flows) {
            $rows += [ordered]@{ name = (New-E2EGuid ('flow-' + $f.n)); type = 'microsoft.powerautomate/cloudflows'; properties = [ordered]@{
                    displayName = $f.n; environmentId = (Get-E2EEnv $f.e).Id; ownerId = (New-E2EGuid $f.o); createdAt = (Get-E2EAgo 150); lastModifiedAt = (Get-E2EAgo 20)
                    workflowEntityId = (New-E2EGuid ('wf-' + $f.n)); isQuarantined = $false; trigger = $f.trigger; powerPlatformConnectors = @($f.c | ForEach-Object { [ordered]@{ connectorId = $_ } }) } }
        }
    }
    elseif ($Types -match 'powerpages/sites') {
        $rows += [ordered]@{ name = (New-E2EGuid 'site'); type = 'microsoft.powerpages/sites'; properties = [ordered]@{
                displayName = 'Fabrikam Partner Portal'; environmentId = (Get-E2EEnv 'prod').Id; siteType = 'Production'; siteVisibility = 'Public'; anonymousAccessAllowed = $true; status = 'Active'; siteUrl = 'https://fabrikam-partners.powerappsportals.com' } }
    }
    elseif ($Types -match 'connectors') {
        foreach ($c in @(@('shared_sharepointonline', 'SharePoint', 'Microsoft', 'Standard'), @('shared_sql', 'SQL Server', 'Microsoft', 'Premium'), @('shared_gmail', 'Gmail', 'Google', 'Standard'), @('shared_dropbox', 'Dropbox', 'Dropbox', 'Standard'), @('shared_office365', 'Office 365 Outlook', 'Microsoft', 'Standard'))) {
            $rows += [ordered]@{ name = $c[0]; displayName = $c[1]; connectorId = $c[0]; publisher = $c[2]; tier = $c[3]; isDeprecated = $false }
        }
    }
    return $rows
}

function global:Get-E2EResponse {
    param([string]$Method, [string]$Uri, $Body)
    $dec = [uri]::UnescapeDataString($Uri)
    $hostName = ([uri]$Uri).Host.ToLower()
    $req = $null
    if ($Body) { try { $req = $Body | ConvertFrom-Json } catch { $req = $null } }
    $empty = [ordered]@{ value = @() }

    if ($hostName -eq 'api.powerplatform.com') {
        if ($dec -match '/resourcequery/resources/query') {
            $types = (@($req.Clauses | Where-Object { $_.FieldName -eq 'type' } | ForEach-Object { $_.Values }) -join ',').ToLower()
            return [ordered]@{ data = @(Get-E2EResourceRows $types) }
        }
        if ($dec -match '/environmentmanagement/environments/([^/?]+)/settings') {
            return [ordered]@{ objectResult = @([ordered]@{ copilotStudio_ConversationAuditLoggingEnabled = $false; copilotStudio_ConnectedAgents = $true; powerApps_AllowCodeApps = $false }) }
        }
        if ($dec -match '/environmentmanagement/environments\?') {
            $rows = @()
            foreach ($e in $global:E2EEnvs) {
                $r = [ordered]@{ id = $e.Id; displayName = $e.Name; type = $e.Type; state = 'Ready'; geo = 'US'; azureRegion = 'westus'; protectionLevel = 'Standard'; adminMode = 'Disabled'
                    createdDateTime = (Get-E2EAgo $e.Age); createdBy = [ordered]@{ id = (New-E2EGuid $e.Creator); type = 'User' }; retentionDetails = [ordered]@{ retentionPeriod = 'P7D' } }
                if ($e.Url) { $r.url = $e.Url; $r.dataverseId = (New-E2EGuid ('dv-' + $e.Key)) }
                $rows += $r
            }
            return [ordered]@{ value = $rows }
        }
        if ($dec -match '/analytics/advisorRecommendations/scenarios') {
            return [ordered]@{ value = @([ordered]@{ scenario = 'UnusedApps'; scenarioName = 'Unused apps' }, [ordered]@{ scenario = 'TenantRoutingRule'; scenarioName = 'Tenant routing rule' }) }
        }
        if ($dec -match '/analytics/advisorRecommendations/UnusedApps/resources') {
            return [ordered]@{ value = @([ordered]@{ resourceName = 'Fabrikam Inspection Checklist'; resourceType = 'canvasapp'; environmentName = 'Fabrikam Production'; resourceUsage = 0 }) }
        }
        if ($dec -match '/analytics/advisorRecommendations/TenantRoutingRule/resources') {
            return (New-E2EError 400 '{"error":{"code":"BadRequest","message":"Recommendation \u0027TenantRoutingRule\u0027 does not support resource listing."}}')
        }
        if ($dec -match '/analytics/advisorRecommendations') {
            return [ordered]@{ value = @(
                    [ordered]@{ scenario = 'UnusedApps'; details = [ordered]@{ resourceCount = 1; lastRefreshedTimestamp = (Get-E2EAgo 1) } }
                    [ordered]@{ scenario = 'TenantRoutingRule'; details = [ordered]@{ resourceCount = 1; lastRefreshedTimestamp = (Get-E2EAgo 1) } }) }
        }
        # Power Platform role-based access control (preview): the four built-in roles, one granular role that is not counted, and assignments at the tenant scope (a user, a group, a
        # service principal and a read-only user), at an environment, expired, and as a virtual grant from an Entra role.
        if ($dec -match '/authorization/roleDefinitions') {
            return [ordered]@{ value = @(
                    [ordered]@{ roleDefinitionId = '95e94555-018c-447b-8691-bdac8e12211e'; roleDefinitionName = 'Power Platform Role Based Access Control Administrator' }
                    [ordered]@{ roleDefinitionId = 'c886ad2e-27f7-4874-8381-5849b8d8a090'; roleDefinitionName = 'Power Platform Reader' }
                    [ordered]@{ roleDefinitionId = 'ff954d61-a89a-4fbe-ace9-01c367b89f87'; roleDefinitionName = 'Power Platform Contributor' }
                    [ordered]@{ roleDefinitionId = '0cb07c69-1631-4725-ab35-e59e001c51ea'; roleDefinitionName = 'Power Platform Owner' }
                    [ordered]@{ roleDefinitionId = (New-E2EGuid 'role-backup-reader'); roleDefinitionName = 'Power Platform Environment Backup Reader' }) }
        }
        if ($dec -match '/authorization/roleAssignments') {
            $tid = $E2E.TenantGuid
            $tenantScope = "/tenants/$tid"
            $one = { param($n, $scope, $role, $type, $who, $extra) $a = [ordered]@{ roleAssignmentId = (New-E2EGuid "ra-$n"); scope = $scope; principalType = $type; principalObjectId = $who; roleDefinitionId = $role
                    createdByPrincipalType = 'User'; createdByPrincipalObjectId = (New-E2EGuid 'avery'); createdOn = (Get-E2EAgo 90); expiresOn = $null; source = 'Direct'; entraRoleName = $null; dataverseRoleName = $null }
                foreach ($k in $extra.Keys) { $a[$k] = $extra[$k] }
                $a }
            $owner = '0cb07c69-1631-4725-ab35-e59e001c51ea'; $contributor = 'ff954d61-a89a-4fbe-ace9-01c367b89f87'; $reader = 'c886ad2e-27f7-4874-8381-5849b8d8a090'
            return [ordered]@{ '@odata.context' = "https://api.powerplatform.com/authorization/tenants/$tid/`$metadata#roleAssignments"; value = @(
                    (& $one 1 $tenantScope $owner 'User' (New-E2EGuid 'avery') @{})
                    (& $one 2 $tenantScope $contributor 'Group' $E2E.Directory[0].Id @{})
                    (& $one 3 $tenantScope $contributor 'ApplicationUser' $E2E.Directory[1].Id @{})
                    (& $one 4 $tenantScope $reader 'User' (New-E2EGuid 'blake') @{})
                    (& $one 5 "$tenantScope/environments/$((Get-E2EEnv 'prod').Id)" $contributor 'User' (New-E2EGuid 'casey') @{})
                    (& $one 6 $tenantScope $owner 'User' (New-E2EGuid 'casey') @{ expiresOn = (Get-E2EAgo 10) })
                    (& $one 7 $tenantScope $owner 'User' (New-E2EGuid 'blake') @{ source = 'EntraRole'; entraRoleName = 'Global Administrator' })
                    (& $one 8 $tenantScope (New-E2EGuid 'role-backup-reader') 'User' (New-E2EGuid 'casey') @{})) }
        }
        return $empty
    }
    if ($hostName -eq 'api.bap.microsoft.com') {
        if ($dec -match 'listtenantsettings') { return [ordered]@{ walkMeOptOut = $false; disableNPSCommentsReachout = $false; powerPlatform = [ordered]@{ governance = [ordered]@{ disableAdminDigest = $false } } } }
        if ($dec -match 'tenantIsolationPolicy') { return [ordered]@{ properties = [ordered]@{ isDisabled = $true; allowedTenants = @() } } }
        return $empty
    }
    if ($hostName -eq 'graph.microsoft.com') {
        if ($dec -match 'directoryObjects/getByIds') {
            $ids = @($req.ids)
            $found = @($global:E2EUsers | Where-Object { $ids -contains $_.Id } | ForEach-Object { [ordered]@{ '@odata.type' = '#microsoft.graph.user'; id = $_.Id; displayName = $_.Name; userPrincipalName = $_.Upn } })
            # A group and a service principal are answered only when the request asks for that type, as the real service does.
            $found += @($E2E.Directory | Where-Object { $ids -contains $_.Id -and @($req.types) -contains ($_.Type -replace '^#microsoft\.graph\.', '') } | ForEach-Object { [ordered]@{ '@odata.type' = $_.Type; id = $_.Id; displayName = $_.Name } })
            return [ordered]@{ value = $found }
        }
        # Microsoft 365 Copilot: one license SKU with the Copilot service plan (five seats bought, three assigned), the usage report that says who used it (CSV, as the v1.0 service
        # answers), and last month's credits by funding class.
        if ($dec -match '/v1\.0/subscribedSkus') {
            return [ordered]@{ value = @([ordered]@{ skuId = (New-E2EGuid 'sku-copilot'); skuPartNumber = 'Microsoft_365_Copilot'; capabilityStatus = 'Enabled'; appliesTo = 'User'
                        prepaidUnits = [ordered]@{ enabled = 5; suspended = 0; warning = 0 }; consumedUnits = 3; servicePlans = @([ordered]@{ servicePlanName = 'M365_COPILOT_APPS' }) }) }
        }
        if ($dec -match '/v1\.0/copilot/reports/getMicrosoft365CopilotUsageUserDetail') {
            $refresh = [datetime]::UtcNow.Date.AddDays(-1)
            $day = { param($ago) if ($null -eq $ago) { '' } else { $refresh.AddDays(-$ago).ToString('yyyy-MM-dd') } }
            $line = { param($u, $ago) '{0},{1},{2},{3},{4},{5}' -f $refresh.ToString('yyyy-MM-dd'), $u.Upn, $u.Name, (& $day $ago), (& $day $ago), 'D28' }
            $lines = @('Report Refresh Date,User Principal Name,Display Name,Last Activity Date,Microsoft Teams Copilot Last Activity Date,Report Period')
            $lines += (& $line (Get-E2EUser 'avery') 2)
            $lines += (& $line (Get-E2EUser 'blake') 60)
            $lines += (& $line (Get-E2EUser 'casey') $null)
            return ($lines -join "`r`n")
        }
        if ($dec -match '/beta/copilot/costManagement/usageReports/fundingUsageRecords') {
            $row = { param($class, $n) [ordered]@{ id = $class; fundingClass = $class; consumedQuantity = $n; unit = 'copilotCredit'; dataStatus = [ordered]@{ latestSourceDateTime = (Get-E2EAgo 1) } } }
            return [ordered]@{ value = @((& $row 'prepaid' 41250.5), (& $row 'payAsYouGo' 1200), (& $row 'overage' 310)) }
        }
        if ($dec -match '/\$batch') {
            $responses = @()
            foreach ($r in @($req.requests)) {
                $uid = [regex]::Match([string]$r.url, '/users/([0-9a-fA-F-]{36})').Groups[1].Value
                $u = $global:E2EUsers | Where-Object { $_.Id -eq $uid } | Select-Object -First 1
                $responses += [ordered]@{ id = $r.id; status = 200; body = [ordered]@{ id = $uid; accountEnabled = [bool]$u.Enabled } }
            }
            return [ordered]@{ responses = $responses }
        }
        return $empty
    }
    return $empty
}

function global:New-E2EError {
    param([int]$Status, [string]$Body = '')
    $ex = New-Object E2EHttpException($Status)
    $er = New-Object System.Management.Automation.ErrorRecord($ex, 'WebCmdletWebResponseException', [System.Management.Automation.ErrorCategory]::InvalidOperation, $null)
    if ($Body) { $er.ErrorDetails = New-Object System.Management.Automation.ErrorDetails($Body) }
    return $er
}

function global:Invoke-RestMethod {
    [CmdletBinding()]
    param([string]$Uri, [string]$Method = 'GET', $Body, $Headers, $ContentType, $TimeoutSec, [Parameter(ValueFromRemainingArguments)]$Rest)
    if ($Uri -match '/devicecode$') {
        return [pscustomobject]@{ device_code = 'e2e-device-code'; user_code = 'E2ETEST01'; verification_uri = 'https://microsoft.com/devicelogin'; expires_in = 900; interval = 5
            message = 'To sign in, use a web browser to open https://microsoft.com/devicelogin and enter the code E2ETEST01.' }
    }
    # The client credentials flow (-AuthMethod ClientSecret or Certificate): the answer is an app-only token, or the error Microsoft Entra ID gives for the credential.
    if ($Uri -match '/token$' -and $null -ne $Body -and $Body -is [System.Collections.IDictionary] -and [string]$Body['grant_type'] -eq 'client_credentials') {
        $answer = Get-E2EAppToken -Uri $Uri -Body $Body
        if ($answer -is [System.Management.Automation.ErrorRecord]) { $PSCmdlet.ThrowTerminatingError($answer) }
        return $answer
    }
    if ($Uri -match '/\.well-known/openid-configuration$') {
        return [pscustomobject]@{ issuer = "https://login.microsoftonline.com/$($E2E.TenantGuid)/v2.0" }
    }
    if ($Uri -match '/token$') {
        $claims = [ordered]@{ tid = $global:E2E.TenantGuid; upn = 'avery.nguyen@fabrikam.example'; name = 'Avery Nguyen'; aud = 'https://api.powerplatform.com'; iss = 'e2e' } | ConvertTo-Json -Compress
        $jwt = "$(ConvertTo-E2EBase64Url '{"alg":"none","typ":"JWT"}').$(ConvertTo-E2EBase64Url $claims).e2e"
        return [pscustomobject]@{ access_token = $jwt; refresh_token = 'e2e-refresh-token'; expires_in = 3600; token_type = 'Bearer' }
    }
    throw "The end-to-end mock does not answer $Uri."
}

# The token endpoint for the client credentials flow. PPCS_E2E_CLIENT_ID is the application the mock knows, PPCS_E2E_EXPECT_SECRET the secret it accepts, and
# PPCS_E2E_CERT_B64 the public certificate (base64 of its DER bytes) whose private key must have signed a client assertion. PPCS_E2E_TOKEN_LOG is a file that gets one
# line for each request (the resource, the kind of credential and whether it was accepted, never the credential itself), PPCS_E2E_EXPIRES_IN sets expires_in and
# PPCS_E2E_FAIL_RESOURCE makes the requests for one resource fail.
function global:Get-E2EAppToken {
    param([string]$Uri, $Body)
    $resource = ([string]$Body['scope']) -replace '/\.default$', ''
    $kind = 'none'
    $fail = $null
    if ([string]$Body['client_id'] -ne $env:PPCS_E2E_CLIENT_ID) { $fail = @(401, 'invalid_client', 'AADSTS700016: Application with identifier was not found in the directory.', 700016) }
    elseif ($Body.Contains('client_secret')) {
        $kind = 'secret'
        if ([string]$Body['client_secret'] -cne [string]$env:PPCS_E2E_EXPECT_SECRET) { $fail = @(401, 'invalid_client', 'AADSTS7000215: Invalid client secret provided. Ensure the secret being sent in the request is the client secret value, not the client secret ID.', 7000215) }
    }
    elseif ($Body.Contains('client_assertion')) {
        $kind = 'certificate'
        $ok = $false
        try {
            $parts = ([string]$Body['client_assertion']).Split('.')
            $fromB64 = { param($s) $s = $s.Replace('-', '+').Replace('_', '/'); switch ($s.Length % 4) { 2 { $s += '==' } 3 { $s += '=' } }; [Convert]::FromBase64String($s) }
            $header = [Text.Encoding]::UTF8.GetString((& $fromB64 $parts[0])) | ConvertFrom-Json
            $claims = [Text.Encoding]::UTF8.GetString((& $fromB64 $parts[1])) | ConvertFrom-Json
            $cert = New-Object System.Security.Cryptography.X509Certificates.X509Certificate2(, [Convert]::FromBase64String($env:PPCS_E2E_CERT_B64))
            $rsa = [System.Security.Cryptography.X509Certificates.RSACertificateExtensions]::GetRSAPublicKey($cert)
            $signed = [Text.Encoding]::ASCII.GetBytes("$($parts[0]).$($parts[1])")
            $sha = [System.Security.Cryptography.SHA256]::Create()
            $thumb = [Convert]::ToBase64String($sha.ComputeHash($cert.RawData)).TrimEnd('=').Replace('+', '-').Replace('/', '_')
            $ok = ($header.alg -eq 'PS256') -and ($header.'x5t#S256' -ceq $thumb) -and ($claims.aud -eq $Uri) -and ($claims.iss -eq $env:PPCS_E2E_CLIENT_ID) -and ($claims.sub -eq $claims.iss) -and
            ([long]$claims.exp -gt [DateTimeOffset]::UtcNow.ToUnixTimeSeconds()) -and $rsa.VerifyData($signed, (& $fromB64 $parts[2]), [System.Security.Cryptography.HashAlgorithmName]::SHA256, [System.Security.Cryptography.RSASignaturePadding]::Pss)
        }
        catch { $ok = $false }
        if (-not $ok) { $fail = @(401, 'invalid_client', 'AADSTS700027: Client assertion failed signature validation.', 700027) }
    }
    else { $fail = @(400, 'invalid_request', 'AADSTS7000218: The request body must contain the following parameter: client_assertion or client_secret.', 7000218) }
    # PPCS_E2E_FAIL_RESOURCE makes the request for one resource fail (a substring of its address), as an expired secret or a refused resource would.
    if (-not $fail -and $env:PPCS_E2E_FAIL_RESOURCE -and $resource -like "*$($env:PPCS_E2E_FAIL_RESOURCE)*") { $fail = @(401, 'invalid_client', 'AADSTS7000222: The provided client secret keys are expired.', 7000222) }
    if ($env:PPCS_E2E_TOKEN_LOG) { Add-Content -LiteralPath $env:PPCS_E2E_TOKEN_LOG -Value ('{0}|{1}|{2}' -f $resource, $kind, $(if ($fail) { 'rejected' } else { 'accepted' })) }
    if ($fail) {
        # The description holds the code and a trace, as the real service writes it. PPCS_E2E_ECHO_SECRET makes it repeat the secret, to prove it is removed from any text.
        $echo = if ($env:PPCS_E2E_ECHO_SECRET -and $Body.Contains('client_secret')) { " Received: $([string]$Body['client_secret'])." } else { '' }
        return (New-E2EError $fail[0] ('{"error":"' + $fail[1] + '","error_description":"' + $fail[2] + $echo + ' Trace ID: 0b5a7d1e-0000-0000-0000-000000000000 Correlation ID: 4f1c1f0e-0000-0000-0000-000000000000 Timestamp: 2026-12-20 12:00:00Z","error_codes":[' + $fail[3] + ']}'))
    }
    $expires = if ($env:PPCS_E2E_EXPIRES_IN) { [int]$env:PPCS_E2E_EXPIRES_IN } else { 3599 }
    $claimsOut = [ordered]@{ tid = $E2E.TenantGuid; appid = $env:PPCS_E2E_CLIENT_ID; oid = (New-E2EGuid 'sp-object'); idtyp = 'app'; aud = $resource; iss = 'e2e'; ver = '1.0' } | ConvertTo-Json -Compress
    $jwt = "$(ConvertTo-E2EBase64Url '{"alg":"none","typ":"JWT"}').$(ConvertTo-E2EBase64Url $claimsOut).e2e"
    return [pscustomobject]@{ token_type = 'Bearer'; expires_in = $expires; ext_expires_in = $expires; access_token = $jwt }
}

function global:Invoke-WebRequest {
    [CmdletBinding()]
    param([string]$Uri, [string]$Method = 'GET', $Headers, [switch]$UseBasicParsing, $Body, $ContentType, $TimeoutSec, [Parameter(ValueFromRemainingArguments)]$Rest)
    $global:E2E.Calls++
    if ($env:PPCS_E2E_AZ_LOG) { Add-Content -LiteralPath $env:PPCS_E2E_AZ_LOG -Value "call|$(([uri]$Uri).Host.ToLower())" }
    # PPCS_E2E_KILL_AT ends the process abruptly at that call, as a closed window or a lost session would.
    if ($env:PPCS_E2E_KILL_AT -and $global:E2E.Calls -ge [int]$env:PPCS_E2E_KILL_AT) { [Environment]::Exit(137) }
    if ($global:E2E.Scenario -eq 'denied') {
        $PSCmdlet.ThrowTerminatingError((New-E2EError 403 '{"error":{"code":"InsufficientDelegatedPermissions","message":"Application missing required delegated permissions: EnvironmentManagement.Environments.Read"}}'))
    }
    # An application (PPCS_E2E_AUTH=app) that was not registered for the BAP API is refused there, and so are the Copilot Cloud Policy and limited mode reads, which accept a signed-in user only.
    if ($env:PPCS_E2E_AUTH -eq 'app') {
        $hostName = ([uri]$Uri).Host.ToLower()
        if ($hostName -eq 'api.bap.microsoft.com') { $PSCmdlet.ThrowTerminatingError((New-E2EError 403 '{"error":{"code":"Forbidden","message":"The application is not registered as a Power Platform admin management application."}}')) }
        if ($hostName -eq 'graph.microsoft.com' -and $Uri -match '/copilot/admin/(policySettings|settings/limitedMode)') { $PSCmdlet.ThrowTerminatingError((New-E2EError 403 '{"error":{"code":"Authorization_RequestDenied","message":"Insufficient privileges to complete the operation."}}')) }
    }
    $res = Get-E2EResponse -Method $Method -Uri $Uri -Body $Body
    if ($res -is [System.Management.Automation.ErrorRecord]) { $PSCmdlet.ThrowTerminatingError($res) }
    # A string is a file (the usage report is CSV) and is sent as it is; anything else is JSON.
    $content = if ($res -is [string]) { $res } else { $res | ConvertTo-Json -Depth 16 -Compress }
    [pscustomobject]@{ StatusCode = 200; Content = $content }
}

# The tenant has no administration module installed whatever this computer has: the data policy check would otherwise try the Power Apps module, which asks for a sign-in.
# PPCS_E2E_AZ=1 is the one exception: it gives the script an Az.Accounts session that belongs to the application of PPCS_E2E_CLIENT_ID (see Get-AzAccessToken below).
function global:Get-Module {
    [CmdletBinding()]
    param([Parameter(Position = 0)][string[]]$Name, [switch]$ListAvailable, [Parameter(ValueFromRemainingArguments)]$Rest)
    if ($env:PPCS_E2E_AZ -and $ListAvailable -and (@($Name) -contains 'Az.Accounts')) { return [pscustomobject]@{ Name = 'Az.Accounts' } }
    if ($ListAvailable -and (@($Name) -match 'PowerApps|MSCommerce|MicrosoftTeams|^Az')) { return $null }
    Microsoft.PowerShell.Core\Get-Module @PSBoundParameters
}

# -AuthMethod Az against the mock (PPCS_E2E_AZ=1): a session of an application, whose tokens carry the claims of an app-only token. PPCS_E2E_AZ_LOG is a file that gets, in the order
# they happen, "token|<resource>" for each token asked for and "call|<host>" for each call to a service, so a test can see whether the tokens were asked for before the calls.
if ($env:PPCS_E2E_AZ) {
    function global:Import-Module {
        [CmdletBinding()]
        param([Parameter(Position = 0)][string[]]$Name)
        if (@($Name) -contains 'Az.Accounts') { return }
        Microsoft.PowerShell.Core\Import-Module @PSBoundParameters
    }
    function global:Get-AzContext { [pscustomobject]@{ Account = 'e2e-az-session' } }
    function global:Get-AzAccessToken {
        [CmdletBinding()]
        param([string]$ResourceUrl)
        $resource = $ResourceUrl.TrimEnd('/')
        if ($env:PPCS_E2E_AZ_LOG) { Add-Content -LiteralPath $env:PPCS_E2E_AZ_LOG -Value "token|$resource" }
        $claims = [ordered]@{ tid = $E2E.TenantGuid; appid = $env:PPCS_E2E_CLIENT_ID; oid = (New-E2EGuid 'sp-object'); idtyp = 'app'; aud = $resource; iss = 'e2e'; ver = '1.0' } | ConvertTo-Json -Compress
        [pscustomobject]@{ Token = "$(ConvertTo-E2EBase64Url '{"alg":"none","typ":"JWT"}').$(ConvertTo-E2EBase64Url $claims).e2e"; ExpiresOn = [DateTimeOffset]::UtcNow.AddMinutes(60) }
    }
}

# No waits: the sign-in poll and every retry return at once.
function global:Start-Sleep { [CmdletBinding()] param([int]$Seconds = 0, [int]$Milliseconds = 0) }
function global:Start-Process { [CmdletBinding()] param([Parameter(Position = 0)][string]$FilePath, [Parameter(ValueFromRemainingArguments)]$Rest) }

# Runs the real script with the arguments in a JSON object (a switch is true, a list is an array) and ends the process with the script's exit code.
function global:Invoke-E2ERun {
    param([Parameter(Mandatory)][string]$Script, [string]$ArgumentJson = $env:PPCS_E2E_ARGS)
    $params = @{}
    $parsed = $ArgumentJson | ConvertFrom-Json
    foreach ($p in $parsed.PSObject.Properties) { $params[$p.Name] = $(if ($p.Value -is [bool]) { [switch]$p.Value } elseif ($p.Value -is [array]) { [string[]]$p.Value } else { $p.Value }) }
    Set-Location (Split-Path -Parent $Script)
    $global:LASTEXITCODE = $null
    try { & $Script @params }
    catch { Write-Output "E2E RUN FAILED: $($_.Exception.Message)"; exit 1 }
    Write-Output "E2E CALLS: $($global:E2E.Calls)"
    exit ([int]$global:LASTEXITCODE)
}
