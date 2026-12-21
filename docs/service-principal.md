# Unattended sign-in as an application (service principal)

A scheduled run or a pipeline step cannot enter a device code, so `-AuthMethod DeviceCode` (the default) needs a person. This page sets the review up to sign in **as an application**: an app registration in your Microsoft Entra tenant with a certificate or a client secret. Nobody signs in, and the review stays read-only.

> **Status.** New in 2.3.0. It was tested against mocked answers only (a mocked token endpoint and a mocked tenant, see `tools\Test-AppOnlyAuth.ps1`), never against a live tenant. Part of what it needs on the Microsoft side is preview, and Microsoft Learn does not say which Power Platform API endpoints accept an application: the role-based access control page points to a "Known limitations" list in the programmability overview that is not on that page (see [What is verified and what is not](#what-is-verified-and-what-is-not)). Earlier versions of this project reported that the inventory API returns 403 to a service principal, and whether the **Power Platform reader** role changes that for every read the review makes has to be tried in your tenant. Run it once by hand and read **Appendix > Getting more coverage** before you rely on a schedule. If the inventory itself is refused, the console warns, the result says `NOT RELIABLE` (or `FAILED` when nearly every call is refused), the tenant is not rated and, with `-FailOn`, the exit code is 3.

## In short

```powershell
# A certificate in your certificate store (recommended)
pwsh -File .\Invoke-PPCSReview.ps1 -TenantId contoso.onmicrosoft.com -AuthMethod Certificate -ClientId <application ID> -CertificateThumbprint <thumbprint> -OutputPath .\out -FailOn High -Quiet

# A PFX file; the password only from the environment
$env:PPCS_CERTIFICATE_PASSWORD = '<password of the PFX file>'
pwsh -File .\Invoke-PPCSReview.ps1 -TenantId contoso.onmicrosoft.com -AuthMethod Certificate -ClientId <application ID> -CertificatePath .\review.pfx -OutputPath .\out -FailOn High -Quiet

# A client secret; the secret only from the environment
$env:PPCS_CLIENT_SECRET = '<the secret value>'
pwsh -File .\Invoke-PPCSReview.ps1 -TenantId contoso.onmicrosoft.com -AuthMethod ClientSecret -ClientId <application ID> -OutputPath .\out -FailOn High -Quiet
```

- **`-TenantId` and `-ClientId` are required.** An application has no home tenant to fall back to, and the default sign-in client (Azure PowerShell) is a public client that cannot sign in with a secret or a certificate. `organizations`, `common` and `consumers` are refused.
- **The secret and the certificate password come only from environment variables** (`PPCS_CLIENT_SECRET`, `PPCS_CERTIFICATE_PASSWORD`), never from a parameter, so they stay out of the shell history and the process listing. Give exactly one certificate source: `-CertificateThumbprint` (the script looks in `Cert:\CurrentUser\My`, then `Cert:\LocalMachine\My`) or `-CertificatePath` (a PFX file).
- **The checks run before anything is sent.** The script refuses a missing `-ClientId` or `-TenantId`, two certificate sources or none, a missing secret, a certificate that cannot be read, has no RSA private key or is outside its validity period, each with what is wrong and what to do. It warns when the certificate expires within 30 days.
- **Every token is asked for again before it expires.** This flow has no refresh token (Microsoft Learn: refresh tokens are never granted with the client credentials flow), so the script requests a new token for a resource when the one it holds is within five minutes of its end. Each resource has its own token (Power Platform API, Microsoft Graph, BAP and every Dataverse environment), so a run of more than an hour keeps its access. A resource whose token request fails is named once in the console, with the `AADSTS` code and never the response, and is not asked again for a minute, so a wrong credential does not become one failed request for every call; the checks that need that resource are Not verified.
- **The report says who ran it.** The console prints `Signed in as application <client ID>`; the cover pages, the document properties and `run-summary.json` (`RunBy`, `Parameters.AuthMethod`, `Parameters.ClientId`, `Parameters.AppOnly`) name the application; the Appendix lists the authentication method with it; and the report's Limitations say what an app-only run is expected to miss.

## Which way to sign in

The script signs in as an application in two ways: with a credential of its own (`-AuthMethod Certificate` or `ClientSecret`), or through an `Az.Accounts` session that already belongs to an application (`-AuthMethod Az`: a managed identity, or a service principal signed in by `azure/login` or an Azure Pipelines service connection). What decides between them for a large tenant is how long the run can last, because every Dataverse environment needs a token of its own and a token ends after about an hour.

| Where the review runs | Sign in with | A run of more than an hour | Notes |
|---|---|---|---|
| Anywhere: a scheduled task, a self-hosted agent, a GitHub-hosted runner, an Azure Pipelines agent | `-AuthMethod Certificate` (or `ClientSecret`) | **Works.** The script asks for a new token itself, for each resource, before the old one ends | You store a credential; a certificate is better than a secret. Set it up below |
| An Azure resource that has a managed identity (a virtual machine, an Automation account, a Container Apps job) | The managed identity: `Connect-AzAccount -Identity`, then `-AuthMethod Az` | **Expected to work.** Azure issues a token when one is asked for and nothing that can run out is involved. Not tested here | No credential to store or rotate. See [Azure managed identity](#azure-managed-identity) |
| Azure Pipelines, with no stored credential | An Azure Resource Manager service connection that uses workload identity federation with a **managed identity**, `AzurePowerShell@5` and `-AuthMethod Az` | **Expected to work.** Microsoft Learn: managed identity tokens last about 24 hours. Not tested here | With an app registration instead of a managed identity, a new token request more than about 10 minutes into the job fails with `AADSTS700024`. See [Azure Pipelines](#azure-pipelines) |
| GitHub Actions, with no stored credential | `azure/login` with OpenID Connect, then `-AuthMethod Az` | **Does not work reliably.** Microsoft Learn: federated tokens time out and may prevent long running tasks from completing | Fine for a small tenant. For a large one use a certificate. See [GitHub Actions](#github-actions) |

## What an app-only run can read

An application reads only what it was given. A person who is Power Platform Administrator and Global Reader reads most of the tenant with one sign-in; an application needs each part set up on its own. Whatever it cannot read is **Not verified**, never a pass, with the HTTP status and what to do (the same wording is in **Appendix > Getting more coverage** and in `run-summary.json`, `CoverageGaps`).

| Source | What the application needs | The review steps that read it (check ID of the step) | Without it |
|---|---|---|---|
| **Power Platform API** (`api.powerplatform.com`): the inventory every step builds on, environments and their settings, governance, Advisor, licensing, flow runs, app sharing | The **Power Platform reader** role, assigned to the service principal at the tenant scope (Power Platform role-based access control, preview). Do not add application permissions: Microsoft Learn says this API uses delegated permissions only | Environments (3.2), Environment settings (14.1), Environment group rules (3.7), Advisor recommendations (2.6), Capacity and billing (15.3), Copilot Studio agents (9.1), Apps, flows and Power Pages sites (7.4), Usage and adoption (18.1), Copilot credit controls (15.2), Shadow environments (2.4), the cross-tenant connection report of Tenant isolation (2.5) and the tenant-wide role assignments of Power Platform role-based access control (2.1, preview) | Nearly every check is Not verified. If the inventory itself is refused, the console warns and the result says `NOT RELIABLE` (or `FAILED` when nearly every call is refused) |
| **Microsoft Graph** (`graph.microsoft.com`), directory | Application permissions with admin consent, see [the table below](#microsoft-graph-application-permissions-by-check) | Owners (5.8, and the owner part of 7.4, 8.1 and 9.9) and Entra roles and Conditional Access (2.1, 2.2, 5.1), with the owner names in the evidence tables and the People and access page | Those checks are Not verified (`-SkipEntra` leaves them out on purpose) |
| **Microsoft Graph**, Microsoft 365 Copilot | Application permissions with admin consent (table below) and, for the agent catalog, a Microsoft Agent 365 license | Copilot licenses (18.9, with the license figures on the Spend and capacity page), the seat activity of those licenses from the Microsoft 365 Copilot usage report (18.9, optional; `-SkipSeatActivity` leaves it out), Microsoft 365 Copilot settings (2.3, enhanced personalization only), Copilot Credits policies and Cowork (15.2), the credits used last month by funding class (15.2) and Microsoft 365 agent catalog (1.7) | Not verified (`-SkipM365Copilot` leaves them out on purpose) |
| **Copilot Cloud Policy settings and limited mode** (Graph) | **Nothing helps.** Microsoft Learn lists no application permission for them (`Application: Not supported`) | The Cloud Policy settings and limited mode in Teams meetings of Microsoft 365 Copilot settings (2.3, 9.6) | Not verified in an app-only run, in a group of its own in the coverage list. Read them with a user sign-in, or in the Microsoft 365 admin center |
| **Business Application Platform** (BAP, `api.bap.microsoft.com`) | **Left out on purpose**, see [Why the BAP checks stay Not verified](#why-the-bap-checks-stay-not-verified) | Managed Environment settings (7.1, 7.6, 9.4), Tenant settings (2.3), Tenant isolation (2.5, the policy), Data policies (4.1 and the other 4.x checks and the Data policies page) and the fallback for the Dataverse URLs of the environments | Not verified. Read them with a user sign-in (a person's run) or leave them out with `-SkipLegacyApis` |
| **Dataverse**, in each environment | An **application user** in the environment with a security role that can read what the Dataverse checks read | The Dataverse steps: Dataverse (6.4), environment security settings (6.6), access review (3.3), teams and team membership (6.2), business units and column security (6.3), agent author roles (9.8), application users (5.4), service endpoints and variables (8.6), agent topics, knowledge and triggers (9.7), flow definitions (8.2) and agent access control and sign-in (9.1) | That environment is Not verified. The console says how many environments it could not read |
| **Copilot Credit usage report** (the Power Platform one, the 18.6 and 18.7 fallback; not the Microsoft 365 Copilot usage report that the seat activity reads) | **Not available.** Microsoft Learn: the usage reports API supports delegated (user) authentication only, application-only tokens are not supported. The script does not request it | Highest Copilot credit consumers (18.6) and Published agents with no consumption (18.7), when the older entitlement insight call is refused | Not verified. The Power Platform admin center shows the same data under Licensing > Copilot Studio |
| **Admin modules** (`-UseAdminModules`) | Not for unattended runs: each module signs in as a person, in a window | Self-service purchase policy (15.7), Copilot policies in Teams (2.3), and the Power Apps module fallback for data policies | The script refuses `-UseAdminModules` with an application sign-in, and `-Profile Deep` does not turn it on |

The Estate, People and access and Spend and capacity pages only explain what the checks read, so they show **Not read** for the parts above, never zero.

### What the Power Platform reader role is expected to cover

Microsoft Learn ([Role-based access control for Power Platform admin center](https://learn.microsoft.com/power-platform/admin/security/role-based-access-control)) says the **Power Platform reader** role carries *all permissions that end with `.Read`*, and that Power Platform roles can't be customized: the more granular role definitions the API lists are "reserved for future use" and can't be assigned yet. So Power Platform reader is the narrowest role you can give the application, and by name it holds permissions this review never uses (reading flows, apps and connections, for example). The table sets each call the review makes to the Power Platform API against the [permission reference](https://learn.microsoft.com/power-platform/admin/programmability-permission-reference), the list of permission names that Microsoft publishes for this API:

| Call (checks) | Permission in the permission reference | Expected with the reader role |
|---|---|---|
| `resourcequery/resources/query`, the inventory (every step) | `ResourceQuery.Resources.Read` | Yes, by name |
| `environmentmanagement/environments` (3.8 and the environment list) | `EnvironmentManagement.Environments.Read` | Yes, by name |
| `environmentmanagement/environments/{id}/settings` (14.1, 11.8, 7.5, 7.9, 9.6, 6.6) | `EnvironmentManagement.Settings.Read` | Yes, by name |
| `governance/crossTenantConnectionReports` (2.5) | `Governance.CrossTenantConnectionReports.Read` | Yes, by name |
| `analytics/advisorRecommendations` (2.6, 18.1, 18.2, 18.3, 18.8, 18.9) | `Analytics.AdvisorRecommendations.Read` | Yes, by name |
| `licensing/billingPolicies` (15.2) | `Licensing.BillingPolicies.Read` | Yes, by name |
| `powerautomate/environments/{id}/flowRuns` (18.4, 18.5) and `powerapps/environments/{id}/apps` (18.2, 18.3) | `PowerAutomate.Flows.Read` and `PowerApps.Apps.Read` | Yes, by name |
| `authorization/roleAssignments` (2.1, preview) | `Authorization.RoleAssignments.Read` | Yes, by name |
| `governance/ruleSets` (3.7); `licensing/billingPolicies/{id}/environments`; `licensing/tenantCapacity`, `licensing/storageWarning` and `licensing/environments/{id}/entitlements` (15.3, 15.2); `licensing/entitlements/MCSMessages/resources` (18.6 and 18.7, deprecated) | None listed | **Unknown.** A role is a list of permission names, so a call that has none listed may not accept it. If it is refused, those findings are Not verified |

"By name" is the most that can be said: Learn does not list which endpoints enforce role-based access for an application (see [What is verified and what is not](#what-is-verified-and-what-is-not)), and a call can be refused whatever the role. A refused call is reported as Not verified with its status and what to do, never as a pass.

## Set it up, step by step

You need someone who can register an app and grant admin consent in Microsoft Entra ID, a Power Platform Administrator (or Power Platform role-based access control administrator) for the role assignment, and someone who can manage users in each Dataverse environment. The review never creates, changes or removes any of this: you do it once, outside the review.

### 1. Register the application

1. Sign in to the [Microsoft Entra admin center](https://entra.microsoft.com), then **Entra ID > App registrations > New registration**.
2. Give it a name such as `GOVerview review`, choose **Accounts in this organizational directory only** and select **Register**. A redirect URI is not needed.
3. Copy the **Application (client) ID** (this is `-ClientId`) and the **Directory (tenant) ID** (this is `-TenantId`).
4. Under **Authentication > Advanced settings**, leave **Allow public client flows** at **No**. A public client cannot sign in with a secret or a certificate (the sign-in fails with `AADSTS700025`).

Microsoft Learn: [Register a Microsoft Entra app and create a service principal](https://learn.microsoft.com/entra/identity-platform/howto-create-service-principal-portal).

### 2. Give it a certificate (recommended) or a client secret

**A certificate.** Microsoft Learn recommends a trusted certificate issued by a certificate authority. Upload its public part (a `.cer` file) under **Certificates & secrets > Certificates > Upload certificate**, and keep the private key where the review runs: in the certificate store (`-CertificateThumbprint`) or in a PFX file (`-CertificatePath`). The script signs a short client assertion with the private key for every token request (header `alg` PS256, `typ` JWT and `x5t#S256`; claims `aud`, `iss`, `sub`, `jti`, `nbf`, `iat`, `exp`, valid for ten minutes), as [Microsoft Learn describes](https://learn.microsoft.com/entra/identity-platform/certificate-credentials). The key must be an RSA key that can sign with PSS padding: a key in the Microsoft Software Key Storage Provider (CNG), a PFX file, or any key on Linux and macOS. A key in an old cryptographic service provider cannot, and the script says so.

For a test, this makes a self-signed certificate and a PFX file in PowerShell 7 on any platform (do not use a self-signed certificate for production):

```powershell
$rsa = [System.Security.Cryptography.RSA]::Create(2048)
$request = [System.Security.Cryptography.X509Certificates.CertificateRequest]::new('CN=GOVerview review', $rsa, [System.Security.Cryptography.HashAlgorithmName]::SHA256, [System.Security.Cryptography.RSASignaturePadding]::Pkcs1)
$certificate = $request.CreateSelfSigned([DateTimeOffset]::UtcNow.AddDays(-1), [DateTimeOffset]::UtcNow.AddDays(365))
[IO.File]::WriteAllBytes('.\review.cer', $certificate.Export('Cert'))            # upload this one to the app registration
[IO.File]::WriteAllBytes('.\review.pfx', $certificate.Export('Pfx', 'choose-a-password'))   # keep this one private
$certificate.Thumbprint
```

**A client secret.** Under **Certificates & secrets > Client secrets > New client secret**, give it a description and a duration, then copy the **Value** at once: Entra shows it only once. Put that value (not the secret ID) in `PPCS_CLIENT_SECRET`. A secret expires on its date and the sign-in then fails with `AADSTS7000222`, so a certificate is the better choice for a schedule.

### 3. Grant Microsoft Graph application permissions

1. In the app registration, open **API permissions > Add a permission > Microsoft Graph > Application permissions**.
2. Select the permissions in [the table below](#microsoft-graph-application-permissions-by-check) for the checks you want, then **Add permissions**.
3. Select **Grant admin consent** (an administrator who can grant it has to do this).

Microsoft Learn: [Configure app permissions for a web API](https://learn.microsoft.com/entra/identity-platform/quickstart-configure-app-access-web-apis#application-permission-to-microsoft-graph). The Copilot cost management permissions may not show in the permission picker yet. Microsoft Learn says so on the [Cost Management API overview](https://learn.microsoft.com/microsoft-365/copilot/extensibility/api/admin-settings/cost-management/overview#permissions), but its only workaround (requesting a scope by its full name) is for delegated permissions and "does not configure or grant application permissions". An application permission is an app role of the Microsoft Graph service principal, so Microsoft Graph itself can tell you whether it exists in your tenant and can grant it, as shown next. If it does not exist, its checks stay Not verified; the review reports it, and nothing else is affected.

**Granting by script.** This is the way to grant a permission that is not in the picker, and the only way for a managed identity, which has no app registration page. Microsoft Learn ([Grant an appRoleAssignment for a service principal](https://learn.microsoft.com/graph/api/serviceprincipal-post-approleassignedto)) names the call (`POST /servicePrincipals/{resource id}/appRoleAssignedTo`, which it recommends over the client side `appRoleAssignments`), the identifiers it needs (`principalId`, `resourceId`, `appRoleId`), the delegated permissions `AppRoleAssignment.ReadWrite.All` and `Application.Read.All`, and the roles that may call it (Privileged Role Administrator is the least privileged built-in role for Microsoft Graph app roles). This project has not run the script below against a tenant:

```powershell
Connect-MgGraph -Scopes 'AppRoleAssignment.ReadWrite.All', 'Application.Read.All'
$graph = Invoke-MgGraphRequest -Method GET -Uri "https://graph.microsoft.com/v1.0/servicePrincipals(appId='00000003-0000-0000-c000-000000000000')?`$select=id,appRoles"
$principal = '<object ID of the enterprise application, or of the managed identity>'
foreach ($permission in 'Directory.Read.All', 'RoleManagement.Read.Directory', 'Policy.Read.All') {
    $role = $graph.appRoles | Where-Object { $_.value -eq $permission -and $_.allowedMemberTypes -contains 'Application' }
    if (-not $role) { Write-Warning "$permission is not an application permission in this tenant."; continue }
    $body = @{ principalId = $principal; resourceId = $graph.id; appRoleId = $role.id } | ConvertTo-Json
    Invoke-MgGraphRequest -Method POST -Uri "https://graph.microsoft.com/v1.0/servicePrincipals/$($graph.id)/appRoleAssignedTo" -Body $body -ContentType 'application/json' | Out-Null
}
```

### 4. Give the application a Power Platform role

Microsoft Learn ([Authentication](https://learn.microsoft.com/power-platform/admin/programmability-authentication-v2)): *Power Platform API uses delegated permissions only at this time. For service principal identities, don't use application permissions. Instead, after you create your app registration, assign it an RBAC role to grant scoped permissions.* The built-in role that fits this review is **Power Platform reader** (`c886ad2e-27f7-4874-8381-5849b8d8a090`): read-only access, all permissions that end in `.Read` ([Role-based access control for Power Platform admin center](https://learn.microsoft.com/power-platform/admin/security/role-based-access-control), preview).

1. Make sure the Power Platform API has a service principal in your tenant. If you do not see **Power Platform API** (`8578e004-a5c6-46e7-913e-12f58912df43`) in the API picker, create it once, as Microsoft Learn ([Authentication](https://learn.microsoft.com/power-platform/admin/programmability-authentication-v2)) describes: `az ad sp create --id 8578e004-a5c6-46e7-913e-12f58912df43` (or `New-MgServicePrincipal -AppId 8578e004-a5c6-46e7-913e-12f58912df43 -DisplayName "Power Platform API"`).
2. Find the **object ID of the enterprise application** of your app registration (**Entra ID > Enterprise applications**, your application, **Object ID**). It is not the application (client) ID.
3. As a Power Platform Administrator or a Power Platform role-based access control administrator, assign the role at the tenant scope with the Power Platform CLI (the `pac authorization` commands are in preview):

```powershell
pac auth create
pac authorization create-role-assignment --role-definition-id "c886ad2e-27f7-4874-8381-5849b8d8a090" --principal-object-id "<enterprise application object ID>" --principal-type "ApplicationUser" --scope "/tenants/<tenant ID>"
pac authorization list-role-assignments --columns "roleAssignmentId,principalObjectId,roleDefinitionId,scope,principalType"
```

The same call over REST (a user token for `https://api.powerplatform.com`, for example from `pac auth token`) is `POST https://api.powerplatform.com/authorization/roleAssignments?api-version=2024-10-01` with the body `{"roleDefinitionId":"c886ad2e-27f7-4874-8381-5849b8d8a090","principalObjectId":"<enterprise application object ID>","principalType":"ApplicationUser","scope":"/tenants/<tenant ID>"}`. Microsoft Learn: [Tutorial: Assign roles to service principals](https://learn.microsoft.com/power-platform/admin/programmability-tutorial-rbac-role-assignment), which assigns the Contributor role; use the Reader role ID above. The [role table](https://learn.microsoft.com/power-platform/admin/security/role-based-access-control#built-in-power-platform-roles) lists `/tenants/{tenant}` as the assignable scope of the built-in roles, while the tutorial says the tenant, an environment group or an environment: assign it at the tenant, which is what a review of the whole tenant needs.

### 5. Create an application user in each Dataverse environment

The Dataverse checks read each environment's own web API. The application needs an **application user** in every environment you want covered (**Power Platform admin center > Environments > the environment > Settings > Users + permissions > Application users > New app user**, add the app, choose a business unit and a security role). An environment can hold one application user for each app registration, and an application user can run in an environment that is secured with a security group without being a member of it ([Manage application users](https://learn.microsoft.com/power-platform/admin/manage-application-users)). The server-to-server pattern needs no delegated permission on the app registration ([Use single-tenant server-to-server authentication](https://learn.microsoft.com/power-apps/developer/data-platform/use-single-tenant-server-server-authentication)). For an Azure managed identity, enter its **Managed Identity Application ID** (its client ID) in the app user dialog, not its name ([Manage application users](https://learn.microsoft.com/power-platform/admin/manage-application-users#create-an-application-user)).

Which security role? The checks read many system tables (the README lists them under Access required). Microsoft Learn documents no built-in role that is limited to exactly those reads, and this project has not verified the privilege list of each check. Environments with a Dataverse database do include predefined roles with names such as **Global Reader**, **Service Reader** and **Support User** ([Role-based security roles for Dataverse](https://learn.microsoft.com/power-platform/admin/database-security#predefined-security-roles)), but Learn lists only their names, not their privileges, so this project cannot say that one of them covers the review's reads: try one in a test environment before you rely on it. **System Administrator** works, but it also lets the application change data, so it is more than a read-only review should hold. The least-privilege choice is a custom security role with read privilege on the tables the Dataverse checks read: start from the tables named in the README and let the findings guide you, because a refused read names the table in the finding's Detail and in `api-log.csv`. An environment with no application user is Not verified, and the console says how many were not covered.

If you have hundreds of environments, creating the users by hand is the real cost of this method: script it outside the review, or limit the review with `-MaxDataverseEnvironments` and read the rest with a user sign-in.

### 6. Run it and check the result

Run the command from [In short](#in-short) once, in a terminal. The console should say:

```
Sign in
  Signed in as application 11111111-2222-4333-8444-555555555555
  Tenant    contoso.onmicrosoft.com (5d2f7a1c-3b84-4e6d-9a10-c47e8b2f6d35)
  App-only run: it reads what this application was given (a Power Platform role, Microsoft Graph
    application permissions, Dataverse application users). Whatever it cannot read is Not verified;
    docs\service-principal.md lists what to set up.
```

Then open **Appendix > Getting more coverage**. A first run usually lists the parts of the table above that are not set up yet. Fix them one at a time and run again, or accept them on purpose: a Not verified finding is unknown, never a pass.

## Microsoft Graph application permissions by check

Every permission below was checked on Microsoft Learn on 20 December 2026 on the page of the Graph call that the review makes, in the column **Application** of its permissions table. All of them need admin consent. "Least privileged" is Microsoft's own label for the call.

| Application permission | The Graph call the review makes | Checks and pages it enables |
|---|---|---|
| `Directory.Read.All` | `POST /v1.0/directoryObjects/getByIds` (owner lookup, users and service principals, up to 1,000 per call) | 5.8 Orphaned assets and 7.4, 8.1, 9.9 (their owner part), the owner names in the evidence tables and on the Estate page |
| `User.Read.All` | `GET /v1.0/users/{id}?$select=id,accountEnabled`, sent in a `$batch` | The disabled-owner part of 5.8, 7.4, 8.1 and 9.9. `Directory.Read.All` is listed for the same call as a higher privileged permission, so it covers this one as well |
| `RoleManagement.Read.Directory` | `GET /v1.0/roleManagement/directory/roleAssignments` (with `$expand=principal`) and `.../roleEligibilitySchedules` | 2.1 admin role members, 2.2 PIM usage, the People and access page. For the eligibility call Microsoft lists `RoleEligibilitySchedule.Read.Directory` as the least privileged and `RoleManagement.Read.Directory` as a higher one; the latter covers both calls |
| `Policy.Read.All` | `GET /v1.0/identity/conditionalAccess/policies` | 5.1 Conditional Access (MFA and legacy authentication) |
| `LicenseAssignment.Read.All` | `GET /v1.0/subscribedSkus` | 18.9 Microsoft Copilot licenses, the license part of the Spend and capacity page |
| `Organization.Read.All` | `GET /v1.0/directory/subscriptions` (optional read) | The subscription status, trial flag and next change of each license on the Spend and capacity page |
| `Reports.Read.All` | `GET /v1.0/copilot/reports/getMicrosoft365CopilotUsageUserDetail(period='D28')` (optional read; a CSV in v1.0) | 18.9 Microsoft 365 Copilot seat activity (the idle seats) and the seat figures on the Spend and capacity page. A tenant can conceal user names in its usage reports, and then only counts are kept |
| `PeopleSettings.Read.All` | `GET /beta/copilot/settings/people/enhancedpersonalization` | 2.3 Copilot enhanced personalization (memory) |
| `CopilotPackages.Read.All` | `GET /v1.0/copilot/admin/catalog/packages` (also needs a Microsoft Agent 365 license) | 1.7 Microsoft 365 agent catalog and pending requests |
| `CopilotCostManagement-Policy.Read.All` | `GET /beta/copilot/costManagement/spendingPolicies` and its `serviceSettings` and `emailThresholdSettings` | 15.2 Copilot Credits spending policies and alerts |
| `CopilotCostManagement-Assignment.Read.All` | `.../spendingPolicies/{id}/microsoft.graph.selectedGroupsSpendingPolicy/assignedGroups` | 15.2 (the groups a policy applies to) |
| `CopilotCostManagement.Read.All` | `GET /beta/copilot/costManagement/getTenantCreditBalance` | 15.2 Copilot Credits balance |
| `CopilotCostManagement-Reports.Read.All` | `GET /beta/copilot/costManagement/usageReports/fundingUsageRecords?month=YYYY-MM` (optional read) | 15.2 Credits used last month by funding class on the Spend and capacity page. Microsoft lists `CopilotCostManagement.Read.All` as the higher privileged permission for this call |
| *None exists* | `GET /beta/copilot/admin/policySettings/{id}` and `GET /v1.0/copilot/admin/settings/limitedMode` | These reads accept delegated permissions only (`CopilotPolicySettings.Read`, `CopilotSettings-LimitedMode.Read`; Microsoft Learn: `Application: Not supported`), so they stay Not verified in an app-only run |

**A shorter list.** `Directory.Read.All` alone also covers the reads that need `User.Read.All`, `LicenseAssignment.Read.All` and `Organization.Read.All`, and is listed for the role assignment calls too. If you accept its breadth (it reads the whole directory), `Directory.Read.All` + `RoleManagement.Read.Directory` + `Policy.Read.All` covers every Entra and license check. `Reports.Read.All` and `CopilotCostManagement-Reports.Read.All` are separate and optional: without them only the seat activity and the credits by funding class are Not verified. The least-privilege list above grants each check only what Microsoft names for it. Microsoft Learn does not say which permission returns the details of the principal that `$expand=principal` adds to a role assignment, and `Directory.Read.All` (which the owner lookup needs anyway) is listed as an alternative for that call.

The Copilot permissions are mostly Microsoft Graph **beta**, which Microsoft can change. An answer that does not have the documented shape is Not verified, never "not configured".

## Why the BAP checks stay Not verified

The tenant settings, tenant isolation policy, data policies and Managed Environment settings are read from `api.bap.microsoft.com`, because `api.powerplatform.com` has no equivalent yet: the [permission reference](https://learn.microsoft.com/power-platform/admin/programmability-permission-reference) of the Power Platform API lists no permission for any of them (its only `Governance` permissions are for cross-tenant connection reports), so no Power Platform role can give an application read access to them, and the [what's new list](https://learn.microsoft.com/power-platform/admin/programmability-whats-new-changed) shows only operations that enable and disable a managed environment (writes), none that read its settings. Microsoft Learn ([Creating a service principal application using PowerShell](https://learn.microsoft.com/power-platform/admin/powershell-create-service-principal) and [using the API](https://learn.microsoft.com/power-platform/admin/powerplatform-api-create-service-principal)) says an application can call that API only after an administrator registers it as a **Power Platform admin management application** (`New-PowerAppManagementApp`, or `PUT .../adminApplications/{client ID}`), and that such an application is treated like a user with the Power Platform Administrator role: *granular roles and permissions can't be assigned to limit their capabilities.*

That is **not read-only**. The registration would give the review's application the right to change tenant settings, so this project does not document how to do it, the script never asks for it, and the BAP checks stay Not verified in an app-only run. If you decide to register an application anyway, that is your decision and your risk, and the review itself still only reads. For the data policies the better route is a periodic review that signs in as a person (`-AuthMethod DeviceCode` or `Az`), which reads all of them.

The console and the report do not suggest the registration either: they say Not verified, with the cause and the action.

## Rotation and storage

- **Prefer a certificate.** Microsoft Learn recommends certificates over secrets. A client secret expires (the sign-in then fails with `AADSTS7000222`) and is a string that travels through environments and logs, a certificate's private key can stay in a store.
- **Store the credential in a secret store**, not in the repository, the pipeline YAML or a shared drive: GitHub Actions secrets, an Azure Pipelines secret variable or a secure file, or Azure Key Vault. The script reads the secret and the PFX password from environment variables only, and never accepts them as a parameter. Clear the variables when the job ends.
- **Rotate before the end date.** An app registration can hold more than one certificate (the `keyCredentials` property is multi-valued, Microsoft Learn), and more than one secret. Add the new credential, switch the pipeline to it, run once, then remove the old one. The script warns when the certificate it loaded expires within 30 days, but it cannot know when a client secret ends: the end date is on the app registration (Certificates & secrets), so put it in a calendar.
- **Least privilege and ownership.** Use an app registration of its own for this review, grant it only the read permissions above, give it at least two owners and review its permissions when you update the script. Set an expiry, and delete the application when you stop the schedule. Check 5.4 lists the application users of every scanned environment and flags those that hold System Administrator, so the review's own application user appears in its report: one more reason to give it a custom read role.
- **The output folder holds tenant data.** An unattended run writes the same files as a person's run. Keep the output in a protected location, and publish only a copy made with `-Redact`.
- **Conditional Access.** A Conditional Access policy can block the token request. The sign-in error then carries `AADSTS53003` (BlockedByConditionalAccess, [Microsoft Learn](https://learn.microsoft.com/entra/identity-platform/reference-error-codes)); ask your identity administrator.

## GitHub Actions

A certificate in a PFX file, kept as two secrets (the file as base64 text and its password). The review output holds tenant data, so the example uploads nothing; if you publish a result, publish a `-Redact` copy.

```yaml
name: GOVerview review
on:
  schedule:
    - cron: '0 5 * * 1'
  workflow_dispatch:

permissions:
  contents: read

jobs:
  review:
    runs-on: windows-latest
    steps:
      - uses: actions/checkout@v4

      - name: Write the certificate
        shell: pwsh
        env:
          PFX_BASE64: ${{ secrets.PPCS_CERTIFICATE_PFX_BASE64 }}
        run: |
          $path = Join-Path $env:RUNNER_TEMP 'review.pfx'
          [IO.File]::WriteAllBytes($path, [Convert]::FromBase64String($env:PFX_BASE64))
          "REVIEW_CERTIFICATE_PATH=$path" | Out-File -FilePath $env:GITHUB_ENV -Encoding utf8 -Append

      - name: Review
        shell: pwsh
        env:
          PPCS_CERTIFICATE_PASSWORD: ${{ secrets.PPCS_CERTIFICATE_PASSWORD }}
        run: >
          ./Invoke-PPCSReview.ps1 -TenantId ${{ vars.PPCS_TENANT_ID }} -AuthMethod Certificate -ClientId ${{ vars.PPCS_CLIENT_ID }}
          -CertificatePath $env:REVIEW_CERTIFICATE_PATH -OutputPath ./out -Format Html -FailOn High -Quiet

      - name: Remove the certificate
        if: always()
        shell: pwsh
        run: Remove-Item -LiteralPath $env:REVIEW_CERTIFICATE_PATH -Force -ErrorAction SilentlyContinue
```

For a client secret, set `PPCS_CLIENT_SECRET: ${{ secrets.PPCS_CLIENT_SECRET }}` in `env` and use `-AuthMethod ClientSecret` (no certificate steps). The step fails with exit code 2 when an open gap reaches the `-FailOn` level (3 when the tenant could not be rated), and under GitHub Actions the gate prints `::error` lines. See [Running in a pipeline](../README.md#running-in-a-pipeline).

**Without a stored credential (OIDC and `-AuthMethod Az`).** The `azure/login` action can sign in to Azure PowerShell with OpenID Connect, so no secret is stored: create a federated identity credential on the app registration ([Microsoft Learn](https://learn.microsoft.com/azure/developer/github/connect-from-azure-openid-connect)), then:

```yaml
permissions:
  id-token: write
  contents: read
steps:
  - uses: actions/checkout@v4
  - uses: azure/login@v3
    with:
      client-id: ${{ secrets.AZURE_CLIENT_ID }}
      tenant-id: ${{ secrets.AZURE_TENANT_ID }}
      allow-no-subscriptions: true
      enable-AzPSSession: true
  - name: Review
    shell: pwsh
    run: ./Invoke-PPCSReview.ps1 -AuthMethod Az -TenantId ${{ secrets.AZURE_TENANT_ID }} -OutputPath ./out -Format Html -FailOn High -Quiet
```

`allow-no-subscriptions: true` is for a tenant that has no Azure subscription (the action requires a `subscription-id` otherwise); `enable-AzPSSession: true` is what gives the review an `Az.Accounts` session ([the action's documentation](https://github.com/Azure/login#readme)). The script then takes the application from the claims of the token (an app-only token has no `scp` claim and no user name, and carries `appid` or `azp`), prints `Signed in as application <ID>` and runs as an app-only run with the same limits and the same setup (Graph permissions, the Power Platform role, application users) as above.

**A limit to know about.** With OpenID Connect, `azure/login` runs `Connect-AzAccount -ServicePrincipal -ApplicationId <client ID> -FederatedToken <the job's token>` (see [the action's source](https://github.com/Azure/login/blob/master/src/PowerShell/AzPSLogin.ps1)), and Microsoft Learn says of that parameter: "Federated tokens also timeout and may prevent long running tasks from completing" ([Connect-AzAccount](https://learn.microsoft.com/powershell/module/az.accounts/connect-azaccount)). Microsoft's troubleshooting guide for the same mechanism in Azure Pipelines describes the error that follows, `AADSTS700024` ("Client assertion is not within its valid time range"): it appears when a command asks for a new access token more than about 10 minutes into the job, and again after about an hour, while an access token that was requested earlier is cached for the commands after it ([Troubleshoot an Azure Resource Manager workload identity service connection](https://learn.microsoft.com/azure/devops/pipelines/release/troubleshoot-workload-identity)). The review therefore asks for the tokens it will need at the start: with `-AuthMethod Az` and an application it asks for the Microsoft Graph token and the token of each Dataverse environment right after the inventory, before the first check, while a new token can still be had (the Power Platform API token comes at sign-in, and the steps that use the BAP API come first). A run that goes on longer than those tokens last, about an hour, loses the checks that need a new one: the console then says `Could not get a token for <host> (AADSTS700024)` once, with what to do, and those checks are Not verified. A review of a small tenant is quick enough. For a large one use a certificate, which the script renews itself, or run on an Azure resource with a managed identity ([below](#azure-managed-identity)). How long the job's token of GitHub stays valid is not something this project could confirm.

## Azure Pipelines

A secret variable is not an environment variable until you map it on the task ([Microsoft Learn](https://learn.microsoft.com/azure/devops/pipelines/process/variables#set-secret-variables)), so map it explicitly. For a client secret in a variable group:

```yaml
steps:
  - pwsh: >
      ./Invoke-PPCSReview.ps1 -TenantId $(PPCS_TENANT_ID) -AuthMethod ClientSecret -ClientId $(PPCS_CLIENT_ID)
      -OutputPath $(Build.ArtifactStagingDirectory)/review -Format Html -FailOn High -Quiet
    displayName: GOVerview review
    env:
      PPCS_CLIENT_SECRET: $(PPCS_CLIENT_SECRET)
```

For a certificate, download a PFX file that you uploaded as a secure file, and map its password the same way. A task that has a `name` exposes the path of the file as `$(<name>.secureFilePath)` ([Microsoft Learn](https://learn.microsoft.com/azure/devops/pipelines/tasks/reference/download-secure-file-v1)):

```yaml
steps:
  - task: DownloadSecureFile@1
    name: pfx
    inputs:
      secureFile: review.pfx
  - pwsh: >
      ./Invoke-PPCSReview.ps1 -TenantId $(PPCS_TENANT_ID) -AuthMethod Certificate -ClientId $(PPCS_CLIENT_ID)
      -CertificatePath $(pfx.secureFilePath) -OutputPath $(Build.ArtifactStagingDirectory)/review -Format Html -FailOn High -Quiet
    displayName: GOVerview review
    env:
      PPCS_CERTIFICATE_PASSWORD: $(PPCS_CERTIFICATE_PASSWORD)
```

Under Azure Pipelines (`TF_BUILD=True`) the gate prints `##vso[task.logissue type=error;]` lines.

**Without a stored credential (workload identity federation).** The `AzurePowerShell@5` task runs a script in an Azure context that is authenticated with the Azure Resource Manager service connection ([Microsoft Learn](https://learn.microsoft.com/azure/devops/pipelines/tasks/reference/azure-powershell-v5)); with a service connection that uses workload identity federation the context is the service principal. Run the review in that session with `-AuthMethod Az`:

```yaml
steps:
  - task: AzurePowerShell@5
    inputs:
      azureSubscription: my-arm-service-connection
      ScriptType: FilePath
      ScriptPath: $(Build.SourcesDirectory)/Invoke-PPCSReview.ps1
      ScriptArguments: -AuthMethod Az -TenantId $(PPCS_TENANT_ID) -OutputPath $(Build.ArtifactStagingDirectory)/review -Format Html -FailOn High -Quiet
      azurePowerShellVersion: LatestVersion
      pwsh: true
```

The same limit applies as for GitHub Actions when the service connection uses an app registration: the application is the service connection's service principal, it needs the same setup, and a new token request more than about 10 minutes into the job fails with `AADSTS700024`. Microsoft Learn's remedy for a run that goes on for about an hour or more is a **service connection that uses workload identity federation with a managed identity**, because managed identity tokens have a lifetime of around 24 hours ([troubleshooting guide](https://learn.microsoft.com/azure/devops/pipelines/release/troubleshoot-workload-identity), [setting up the service connection](https://learn.microsoft.com/azure/devops/pipelines/release/configure-workload-identity)). Then the application the review runs as is the managed identity: give **it** the Power Platform reader role (Power Platform role-based access control accepts managed identities, by their enterprise application object ID), the Microsoft Graph application permissions ([granting by script](#3-grant-microsoft-graph-application-permissions) is the only way for a managed identity) and an application user in each Dataverse environment (enter its Managed Identity Application ID). This project has not tried a managed identity service connection.

Microsoft Learn's other tip fits the review as well: ask for the tokens at the start, because a token that was requested earlier is cached for the commands after it. With `-AuthMethod Az` and an application, the review does that: right after the inventory, before the first check, it asks for the Microsoft Graph token and the token of each Dataverse environment it is going to scan (the Power Platform API token comes at sign-in, and the steps that use the BAP API come first). A run is then good for as long as those tokens last, about an hour, and not for the 10 minutes of the pipeline's own token. A run that goes on longer than that loses the checks that need a new token.

## Azure managed identity

When the review runs on an Azure resource that has a managed identity (a virtual machine, an Automation account, a Container Apps job), the identity is the application and there is no credential to store, rotate or leak. The script needs no new parameter: sign in with `Az.Accounts` and run the review with `-AuthMethod Az`. The token's claims tell the script that the sign-in belongs to an application (no user, no `scp` claim, `appid` or `azp`), so it runs as an app-only run.

```powershell
Connect-AzAccount -Identity            # system-assigned; add -AccountId <client ID> for a user-assigned identity
pwsh -File .\Invoke-PPCSReview.ps1 -AuthMethod Az -TenantId <tenant> -OutputPath .\out -FailOn High -Quiet
```

Microsoft Learn ([Connect-AzAccount](https://learn.microsoft.com/powershell/module/az.accounts/connect-azaccount)): `-Identity` logs in with a managed service identity and `-AccountId` takes the client ID of a user-assigned one. If the identity has no role on an Azure subscription, `Connect-AzAccount` may need `-SkipContextPopulation` ("Skips context population if no contexts are found"); check that `Get-AzContext` returns a context before you run the review.

What was said above about what an app-only run can read applies to the managed identity, with three differences, each documented by Microsoft:

- **The role.** Power Platform role-based access control accepts managed identities, system-assigned and user-assigned, by their enterprise application object ID (the object ID of the identity's service principal, not its client ID). Assign **Power Platform reader** to it as in [step 4](#4-give-the-application-a-power-platform-role).
- **Microsoft Graph application permissions.** A managed identity has no app registration page, so the permissions are granted by script, as shown under [step 3](#3-grant-microsoft-graph-application-permissions).
- **Dataverse.** Create the application user with the identity's **Managed Identity Application ID** (its client ID), not its name ([Manage application users](https://learn.microsoft.com/power-platform/admin/manage-application-users#create-an-application-user)).

A managed identity does not depend on the short-lived token of a pipeline, so the limit described under [GitHub Actions](#github-actions) is not expected to apply to it. This route has not been tried by this project against a live tenant or a managed identity.

## Why there is no `-AuthMethod FederatedToken`

A federated credential sends a JWT from another identity provider (for example the OIDC token of a GitHub Actions job) as the client assertion, and Microsoft Learn describes the request as the certificate request with that JWT ([client credentials flow](https://learn.microsoft.com/entra/identity-platform/v2-oauth2-client-creds-grant-flow#third-case-access-token-request-with-a-federated-credential)). A review needs a new token for every resource it reads (and one for each Dataverse environment), and the assertion that was passed in once runs out: Microsoft Learn says federated tokens time out and may prevent long running tasks from completing ([Connect-AzAccount](https://learn.microsoft.com/powershell/module/az.accounts/connect-azaccount)), and for Azure Pipelines that a new token request fails with `AADSTS700024` after about 10 minutes ([troubleshooting guide](https://learn.microsoft.com/azure/devops/pipelines/release/troubleshoot-workload-identity)). A new assertion has to be asked for from the CI provider, which is a call to a host that is not a Microsoft endpoint, and this script talks to Microsoft endpoints only. So the script has no such parameter. The `-AuthMethod Az` route above is how a federated credential is used: `Connect-AzAccount` takes the assertion, and the script asks for its tokens at the start (see above), which is what Learn advises for this error. For a run of any length use a certificate, which the script renews itself, or a managed identity.

## Troubleshooting the sign-in

The console says `ERROR` with a cause and a `Try` line. Both are chosen from the `AADSTS` code in the answer of Microsoft Entra ID ([the error code reference](https://learn.microsoft.com/entra/identity-platform/reference-error-codes)); the response itself and the credential are never printed. Microsoft says these codes are for people to read and not a stable interface, so the script uses them only to choose the words, never to decide what to do. After the sign-in, a token request that fails for one resource is named once as `Could not get a token for <host> (AADSTS...)`, with what to do for `AADSTS700024` and `AADSTS50196`, and the checks that need that token are Not verified.

| Code | What Microsoft says | What to do |
|---|---|---|
| `AADSTS7000215` | Invalid client secret is provided | Use the secret **value** (shown once), not the secret ID, in `PPCS_CLIENT_SECRET`, or create a new secret |
| `AADSTS7000222` | The provided client secret keys are expired | Create a new secret, or use a certificate |
| `AADSTS700016` | The application was not found in the directory/tenant | Check `-ClientId` and `-TenantId` |
| `AADSTS90002` | The tenant name wasn't found | `-TenantId` is the domain or ID of the tenant that owns the app registration |
| `AADSTS700027` or `AADSTS50012` | Client assertion failed signature validation, or authentication failed with this certificate | Upload this certificate to the app registration, and check that the thumbprint or file and `-ClientId` belong together |
| `AADSTS700024` | Client assertion is not within its valid time range. Microsoft Learn ([MSAL troubleshooting](https://learn.microsoft.com/entra/msal/dotnet/advanced/exceptions/confidential-client-troubleshoot#client-credential-errors)): the certificate that signs the assertion has expired, or the system clock is significantly skewed. In an Azure Pipelines job, a new token was asked for more than about 10 minutes in ([troubleshooting guide](https://learn.microsoft.com/azure/devops/pipelines/release/troubleshoot-workload-identity)) | Certificate: check its end date and synchronize the clock of this computer. `-AuthMethod Az` in a pipeline: use a certificate or a managed identity, see [GitHub Actions](#github-actions) |
| `AADSTS50196` | Microsoft Entra ID throttled the token requests (Microsoft Learn associates it with HTTP 429) | Run again later. The script already asks again up to twice, after the pause the service asks for |
| `AADSTS700025` | Client is public, so neither `client_assertion` nor `client_secret` should be presented | Set **Allow public client flows** to **No** on the app registration |
| `AADSTS7000112` | The application is disabled | Ask your identity administrator to enable it |
| `AADSTS500011` | The resource principal wasn't found in the tenant | If it is the Power Platform API, create its service principal (`az ad sp create --id 8578e004-a5c6-46e7-913e-12f58912df43`); otherwise check `-TenantId` |

After a good sign-in, every other problem is a Not verified finding, never an error. The usual ones are in [Troubleshooting](troubleshooting.md): HTTP 401 and 403 from `api.powerplatform.com` (the Power Platform reader role), `graph.microsoft.com` (application permissions and admin consent) and a Dataverse URL (an application user and a security role).

## How the secret is handled

The secret, the certificate and the PFX password live in memory only. They are never written to the console, `api-log.csv`, `run-summary.json`, a checkpoint, `partial\`, `PPCS-error.log` or any other file, and never put in an exception message: every text that comes from a service answer or an error passes through `Protect-ErrorText`, which removes the secret and the password wherever they appear, and a failed token request is shown as a cause and an action chosen from its `AADSTS` code, never as the response. The signed client assertion is made for each request and never kept. A checkpoint (`-CheckpointPath`) is tied to `-ClientId` and `-AuthMethod` and holds no credential. `-Redact` replaces the application ID with a pseudonym in every file. `tools\Test-AppOnlyAuth.ps1` checks all of this, with a secret that the mocked service echoes back on purpose.

## What is verified and what is not

**Checked on Microsoft Learn on 20 December 2026:** the client credentials request for a secret and for a certificate; the client assertion format (`alg` PS256, `x5t#S256`, the claims and PSS padding); that refresh tokens are never granted with this flow; that the Power Platform API uses delegated permissions only and gives a service principal access through a role; the Power Platform reader role, its role ID and that it carries all permissions that end with `.Read`; the role assignment call and who may make it; the permission reference of the Power Platform API (it lists no permission for tenant settings, the tenant isolation policy, data policies or Managed Environment settings) and its what's new list (operations that enable and disable a managed environment, none that read its settings); the application permission of every Graph call in the table above (the usage report and the funding report accept `Reports.Read.All` and `CopilotCostManagement-Reports.Read.All` as application permissions; two Copilot calls accept delegated permissions only); the Graph call that grants an app role (`appRoleAssignedTo`); the application user and server-to-server pattern for Dataverse, and that an application user can be created for a managed identity; that the usage report API accepts a signed-in user only; that registering an application for the BAP API gives it Power Platform Administrator permissions; that `Connect-AzAccount -FederatedToken` is documented to time out; what Azure Pipelines documents about `AADSTS700024` for workload identity federation; and the meaning of each `AADSTS` code in the troubleshooting table.

**Not verified:**

- **Which Power Platform API endpoints accept an application.** The role-based access control page says the list is under "Known limitations" in the [programmability overview](https://learn.microsoft.com/power-platform/admin/programmability-extensibility-overview), and that section is not on the page (checked on 20 December 2026). The Power Platform reader role carries every `.Read` permission, so the calls that have a `.Read` permission in the permission reference are expected to be allowed (see [the table above](#what-the-power-platform-reader-role-is-expected-to-cover)), but Microsoft Learn does not say so per endpoint, and some calls have no permission listed at all: the reference of the Resource Query call that the inventory (and so every step) builds on lists only the `.default` scope and says nothing about roles. A call that is refused is Not verified with its HTTP status, and an inventory that is refused makes the run `NOT RELIABLE` or `FAILED`. Earlier versions of this project reported that the inventory API returns 403 to a service principal; whether the Power Platform reader role changes that for the inventory has not been tested in a live tenant by this project.
- **The role assignments read as an application (2.1).** The documented read is `GET authorization/roleAssignments` on the Power Platform API. Whether the Power Platform reader role of a service principal allows it (it needs `Authorization.RoleAssignments.Read`, which the Reader role should carry) has not been tested in a live tenant by this project; a refusal is Not verified with its HTTP status.
- **The Copilot Credits reads as an application (15.2).** The Microsoft 365 Copilot Cost Management API overview says that its permission tables do not guarantee that an operation is available with every listed permission, and that the availability of `CopilotCostManagement.Read.All` for the spending policy, settings, recipient, assignment and user balance reads "isn't yet confirmed" for delegated or application access ([Microsoft Learn](https://learn.microsoft.com/microsoft-365/copilot/extensibility/api/admin-settings/cost-management/overview#permissions)). The table above names the granular permission that the page of each call lists, but this project has not tested that a tenant accepts it for an application; a refusal is Not verified with its HTTP status.
- **The behavior against a live tenant.** Everything here was tested against mocks, with one exception: two requests with made-up identifiers were sent to the real Microsoft Entra endpoints (a client credentials request for a tenant that does not exist, which Entra answers with `AADSTS90002` and the script turns into its `ERROR` and `Try` lines without the secret in them; and the tenant ID lookup through the public OpenID configuration document, which returns the right ID for a real domain and nothing for a made-up one). Nothing in any tenant was touched. The messages for an unregistered BAP application and for a Dataverse environment without an application user are the service's own words, shown as they come.
- **The managed identity routes and the early token requests.** Not tried against a live tenant: `Connect-AzAccount -Identity`, a managed identity service connection in Azure Pipelines, and the tokens that an app-only `-AuthMethod Az` run asks for at the start (they are tested against mocked `Az.Accounts` functions). The lifetimes quoted above (about 10 minutes for the token of an Azure Pipelines job when a new token is asked for, about 24 hours for a managed identity, about an hour for an access token) are Microsoft's; the lifetime of the job token of GitHub was not found.
- **The exact privileges a Dataverse read-only role needs.** See step 5.
- **The assignment scope.** The Learn role table lists the tenant as the assignable scope of the built-in roles, the tutorial also mentions environment group and environment scope, and the page notes that scopes below the tenant are not finished for the admin center. The review assumes the tenant scope.
