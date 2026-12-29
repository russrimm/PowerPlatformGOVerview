# What it checks

Part of [PowerPlatformGOVerview](../README.md). This is the full entry for every automated check, kept in step with `Invoke-PPCSReview.ps1` by `tools\Test-ReadmeCoverage.ps1` (see [Contributing](../CONTRIBUTING.md)). The same checks, one row each with the recommended setting, are in the generated [check reference](check-reference.md). [Power Platform 360 coverage review](power-platform-360-parity.md) maps what that Microsoft Power CAT sample evaluates to these checks.

Every automated finding is listed below, grouped like the report: six sections and 18 areas. For a one-row-per-check view with the recommended setting, see [the check reference](check-reference.md). IDs are the numbered items of the assessment framework. A few IDs carry several findings. For each finding you get how it is rated, the **Do** and **Why** shown in the report, and the same Microsoft Learn references the report links to.

- **How it is rated** names the result each condition produces. "Critical", "High" and similar words are the severity used when the finding is a gap.
- **Heuristic** findings are pattern-based. **Sample** findings read only part of the tenant. Neither is proof; verify before reporting.
- Findings that say "Needs the Dataverse agent scan" or "flow definition scan" run unless you pass `-SkipDataverse` or `-SkipDeepScan`.
- Where an item needs data the signed-in user cannot read, the finding is **Not verified** instead of Pass.
- A finding labeled `<Role>`, `<scenario>`, `<policy>` or `<N>` repeats once per role, Advisor scenario, policy or configured number of days.
- Findings with no **Do** are informational. They show inventory or context, and appear in the report without a recommendation.

## Foundation

### 1. Governance and ownership

*Why this area matters:* Technology controls fail without clear ownership. A defined operating model decides who can build what, where, with which data, and who answers when something goes wrong.

- **1.3** **Maker welcome content on managed environments**
  - **Rated:** Pass when every assessed managed environment (outside environment groups) has welcome content, otherwise Info. Judged only when the environment API returns the welcome fields; if it does not, nothing is reported and the item stays on the manual list. Never a gap.
  - **Do (optional):** add maker welcome content that explains what the environment is for, which data is allowed and who to ask for help (PPAC > Environments > Edit Managed Environments > Maker welcome content).
  - **Why:** Welcome content tells new makers where to build, what data is allowed and who to ask, before they create anything.
  - **Learn:** [Maker welcome content](https://learn.microsoft.com/en-us/power-platform/admin/welcome-content); [Implement reactive governance controls](https://learn.microsoft.com/en-us/power-platform/guidance/adoption/reactive-governance); [Rules for environment groups](https://learn.microsoft.com/en-us/power-platform/admin/environment-groups-rules)
- **1.3** **Environment group rule: MakerOnboarding**
  - **Rated:** Pass when at least one environment group rule set of this type exists, otherwise Info.
  - **Do:** No action; informational.
  - **Learn:** [Rules for environment groups](https://learn.microsoft.com/en-us/power-platform/admin/environment-groups-rules); [Environment groups](https://learn.microsoft.com/en-us/power-platform/admin/environment-groups)
- **1.5** **Exception register (accepted risks)**
  - **Rated:** Only when you pass `-ExceptionsPath`; otherwise the item stays on the manual list. Pass when every active exception has an owner and an expiry date, none is expired or invalid, and none was last approved or reviewed more than 90 days ago. Warning otherwise. Info when the file has no rows.
  - **Do:** Renew or remove expired exceptions, give every exception an owner and an expiry date, and review each one at least every quarter.
  - **Why:** Time-boxed, owned exceptions keep accepted risk visible and reviewed, so a temporary exemption cannot quietly become a permanent, undocumented one.
  - **Learn:** [Manage Power Platform adoption at scale](https://learn.microsoft.com/en-us/power-platform/guidance/adoption/govern-at-scale); [Power Platform governance overview and strategy](https://learn.microsoft.com/en-us/power-platform/guidance/adoption/admin-best-practices)
- **1.6** **Asset inventory totals**
  - **Rated:** Informational. Counts of apps, flows, agents and Power Pages sites from the inventory.
  - **Do:** No action; informational.
  - **Learn:** [Power Platform inventory](https://learn.microsoft.com/en-us/power-platform/admin/power-platform-inventory); [Power Platform inventory API](https://learn.microsoft.com/en-us/power-platform/admin/inventory-api); [Manage your Copilot Studio projects](https://learn.microsoft.com/en-us/microsoft-copilot-studio/guidance/sec-gov-intro)
- **1.7** **Agent registry from inventory**
  - **Rated:** Informational. Agents by creating surface and harness, with owner, authentication, channels and publish date.
  - **Do:** Reconcile this registry with Microsoft 365 admin center Agents and any Foundry agents; every agent needs an owner and lifecycle state.
  - **Why:** You cannot govern what you cannot see, so a current inventory of apps, flows and agents is the baseline for every other control.
  - **Learn:** [Power Platform inventory](https://learn.microsoft.com/en-us/power-platform/admin/power-platform-inventory); [Power Platform inventory API](https://learn.microsoft.com/en-us/power-platform/admin/inventory-api); [Manage your Copilot Studio projects](https://learn.microsoft.com/en-us/microsoft-copilot-studio/guidance/sec-gov-intro)

- **1.7** **Microsoft 365 agent catalog**
  - **Rated:** Informational. Reads the agent catalog behind the Agents page of the Microsoft 365 admin center (`GET /v1.0/copilot/admin/catalog/packages`, delegated `CopilotPackages.Read.All`, up to 50 pages): agent packages by type (Microsoft, external, shared, custom), how many are blocked, and how many external, shared and custom packages are available to all users or deployed to all users. The evidence lists those packages with the widest reach first. Only packages that contain an agent are counted, not plugins, MCP servers or skills. Needs a Microsoft Agent 365 license and a role such as AI Administrator; otherwise Not verified. A catalog longer than 50 pages is labeled Sample and its counts are a floor.
  - **Do (optional):** review the external, shared and custom agents that are available or deployed to all users, and confirm that each has an owner and a reason to be tenant-wide (Microsoft 365 admin center > Agents (the Agent Registry)). Shown only when there are any.
  - **Why:** Agents built by partners and colleagues can be made available or deployed to everyone, so the catalog shows which ones reach the whole tenant and who answers for them.
  - **Learn:** [Manage agents in the Microsoft 365 admin center](https://learn.microsoft.com/en-us/microsoft-agent-365/admin/manage-copilot-agents-integrated-apps); [Agent 365 Package Management API overview](https://learn.microsoft.com/en-us/microsoft-365/copilot/extensibility/api/admin-settings/package/overview)
- **1.7** **Microsoft 365 agent packages with pending requests**
  - **Rated:** Informational. The packages with a pending user request (publish, activate, access or update) and the most recent package update. The dates are when each package was last modified, not when the request was submitted. Not verified when the call fails.
  - **Do (optional):** review the pending agent requests so that people are not left waiting and nothing is approved unseen (Microsoft 365 admin center > Agents (the Agent Registry)). Shown only when requests are pending.
  - **Why:** People ask administrators to approve agents, so the queue shows what they want to use and whether requests are being answered.
  - **Learn:** [Manage agents in the Microsoft 365 admin center](https://learn.microsoft.com/en-us/microsoft-agent-365/admin/manage-copilot-agents-integrated-apps); [Agent 365 Package Management API overview](https://learn.microsoft.com/en-us/microsoft-365/copilot/extensibility/api/admin-settings/package/overview)

### 2. Tenant settings and admin access

*Why this area matters:* Tenant-level switches and admin roles set the ceiling for everything below them. A few over-privileged or standing admin accounts can undo every other control.

- **2.1** **`<Role>`: active members (Global Administrator, Power Platform Administrator, Dynamics 365 Administrator)**
  - **Rated:** Critical. Fail above 5 active user assignments in a role; Warning above 3 for the two Power Platform roles; otherwise Pass. Eligible (PIM) assignments are shown for comparison.
  - **Do:** Reduce standing assignments; use Environment Admin or System Administrator where possible and make the rest PIM-eligible.
  - **Why:** Standing admin accounts are the highest-value targets in the tenant, so fewer of them means less damage if one is compromised.
  - **Learn:** [Use service admin roles to manage your tenant](https://learn.microsoft.com/en-us/power-platform/admin/use-service-admin-role-manage-tenant); [Use Entra Privileged Identity Management in the admin center](https://learn.microsoft.com/en-us/power-platform/admin/manage-high-privileged-admin-roles); [Best practices for Microsoft Entra roles](https://learn.microsoft.com/en-us/entra/identity/role-based-access-control/best-practices)
- **2.1** **Power Platform role-based access control: tenant-wide privileged roles**
  - **Rated:** High. Reads the tenant's Power Platform role assignments (`GET /authorization/roleAssignments?api-version=2024-10-01`, Power Platform API, preview, delegated `Authorization.Read` and, for the signed-in user, the role-based access control permission `Authorization.RoleAssignments.Read` at `/tenants/{tenantId}`) and the role names (`GET /authorization/roleDefinitions`), and counts the principals that hold Power Platform Owner, Contributor or RBAC Administrator at the tenant scope, which every environment group and environment inherits. Warning above 5 principals (this script's own threshold, the same as for the Entra admin roles above; Microsoft publishes none); Info with a "Recommended" action when a group holds one of the roles, because group membership is not read and the members are not listed; otherwise Pass. A principal counts once however many of these roles it holds, and RBAC Administrator counts because it can grant itself any role. Assignments that come from an Entra or Dataverse role, assignments at a scope narrower than the tenant, expired assignments and the read-only Reader role are listed in the evidence and not counted. An empty list is Info ("returned no role assignments"), never a Pass, and a list longer than the pages the script reads is labeled Sample and its counts are a floor. A refused call (the default sign-in client may not carry `Authorization.Read`, and the signed-in user needs the role-based access control permission, which the built-in Power Platform Reader role includes) or an answer that is not in the documented shape is Not verified at Medium severity, with the exact action to take. The read also runs with `-SkipEntra` and `-AuthMethod Token`; the principals are then shown by ID, because their names come from Microsoft Graph. Assignments at an environment group or environment scope are not read: Microsoft documents a preview search and a list for each scope, and the script does not call them yet. The People and access page lists the same holders.
  - **Do:** Review each principal in the evidence: remove the assignments that are no longer needed and give the Power Platform Reader role where read access is enough. Each of them can change access to every environment (an RBAC Administrator can grant itself any role). For a group, confirm who its members are and who can change the group, because every member holds the role. Shown when more than 5 principals hold these roles or a group holds one.
  - **Why:** A Power Platform role assigned at the tenant scope is inherited by every environment group and environment, so Owner, Contributor or RBAC Administrator held there is as powerful as an admin role: keep it to a few named people.
  - **Learn:** [Role-based access control for the Power Platform admin center (preview)](https://learn.microsoft.com/en-us/power-platform/admin/security/role-based-access-control); [Role Based Access Control - List Role Assignments (Power Platform API, preview)](https://learn.microsoft.com/en-us/rest/api/power-platform/authorization/role-based-access-control/list-role-assignments); [Tutorial: Assign roles to service principals (preview)](https://learn.microsoft.com/en-us/power-platform/admin/programmability-tutorial-rbac-role-assignment)
- **2.2** **`<Role>`: PIM just-in-time usage**
  - **Rated:** Critical. Warning when a role has active assignments but no eligible (PIM) assignments; otherwise Pass. Skipped when eligibility cannot be read.
  - **Do:** No eligible assignments found; convert standing assignments to PIM-eligible with MFA and approval.
  - **Why:** Just-in-time activation through PIM limits how long admin rights exist and adds approval, MFA and an audit trail.
  - **Learn:** [Use service admin roles to manage your tenant](https://learn.microsoft.com/en-us/power-platform/admin/use-service-admin-role-manage-tenant); [Use Entra Privileged Identity Management in the admin center](https://learn.microsoft.com/en-us/power-platform/admin/manage-high-privileged-admin-roles); [Best practices for Microsoft Entra roles](https://learn.microsoft.com/en-us/entra/identity/role-based-access-control/best-practices)
- **2.3** **Tenant settings snapshot**
  - **Rated:** Informational. Every tenant setting the service returns, to compare with your documented baseline.
  - **Do:** No action; informational.
  - **Learn:** [Tenant settings](https://learn.microsoft.com/en-us/power-platform/admin/tenant-settings); [Power Platform governance overview and strategy](https://learn.microsoft.com/en-us/power-platform/guidance/adoption/admin-best-practices)
- **2.3** **Microsoft 365 Copilot image generation (Designer)**
  - **Rated:** Informational. Reads the Cloud Policy setting `microsoft.copilot.imagegeneration` (`GET /beta/copilot/admin/policySettings/{id}`, delegated `CopilotPolicySettings.Read`): 1 blocks access to Designer image generation, 0 or no value keeps it. Info with the configured value, or "Not configured" with a "Recommended" action. A setting that only a group-level Cloud Policy configures (HTTP 422), more group-level policies than the preview endpoint supports (HTTP 502), or an answer without a `value` is Not verified, never "not configured".
  - **Do (optional):** decide whether users may generate images with Designer in Copilot. To block it, turn on the "Control access to Designer Image Generation" Cloud Policy in the Microsoft 365 Apps admin center. Shown only when the setting is not configured.
  - **Why:** These Microsoft 365 admin settings decide which Copilot features people can use, so they are worth setting on purpose instead of leaving to defaults.
  - **Learn:** [Configure Microsoft Copilot settings in the Microsoft 365 admin center](https://learn.microsoft.com/en-us/copilot/implement/configure-copilot-admin-center); [Get copilotPolicySetting](https://learn.microsoft.com/en-us/microsoft-365/copilot/extensibility/api/admin-settings/copilotpolicysetting-get)
- **2.3** **Microsoft 365 Copilot access to the open file (users without a Copilot license)**
  - **Rated:** Informational. Cloud Policy setting `microsoft.copilot.blockaccesstoopenfiles`: 1 blocks Copilot from using the file a user has open. It applies only to users without a Microsoft 365 Copilot license, and in Outlook, blocking access also removes every entry point to Copilot Chat. Same read, values and Not verified rules as image generation.
  - **Do (optional):** decide whether users without a Copilot license may ask Copilot about the file they have open, and set the "Block Copilot Access to Open Content" Cloud Policy in the Microsoft 365 Apps admin center to match. Shown only when the setting is not configured.
  - **Why:** These Microsoft 365 admin settings decide which Copilot features people can use, so they are worth setting on purpose instead of leaving to defaults.
  - **Learn:** [Configure Microsoft Copilot settings in the Microsoft 365 admin center](https://learn.microsoft.com/en-us/copilot/implement/configure-copilot-admin-center); [Get copilotPolicySetting](https://learn.microsoft.com/en-us/microsoft-365/copilot/extensibility/api/admin-settings/copilotpolicysetting-get)
- **2.3** **Microsoft 365 Copilot Chat pinned in Microsoft 365 apps**
  - **Rated:** Informational. Cloud Policy setting `microsoft.copilot.copilotchatpinning` (1 means pinned). Microsoft Learn says that as of January 20, 2026 this policy no longer governs the Microsoft Copilot app. Same read and Not verified rules as image generation.
  - **Do:** No action; informational.
  - **Learn:** [Configure Microsoft Copilot settings in the Microsoft 365 admin center](https://learn.microsoft.com/en-us/copilot/implement/configure-copilot-admin-center); [Get copilotPolicySetting](https://learn.microsoft.com/en-us/microsoft-365/copilot/extensibility/api/admin-settings/copilotpolicysetting-get)
- **2.3** **Admin Copilot in the Microsoft 365 admin center**
  - **Rated:** Informational. Cloud Policy setting `microsoft.copilot.allowinadmincenters` (1 lets tenant admins use Admin Copilot in the admin centers). Same read and Not verified rules as image generation.
  - **Do:** No action; informational.
  - **Learn:** [Configure Microsoft Copilot settings in the Microsoft 365 admin center](https://learn.microsoft.com/en-us/copilot/implement/configure-copilot-admin-center); [Get copilotPolicySetting](https://learn.microsoft.com/en-us/microsoft-365/copilot/extensibility/api/admin-settings/copilotpolicysetting-get)
- **2.3** **Microsoft 365 Copilot limited mode in Teams meetings**
  - **Rated:** Informational. Reads limited mode (`GET /v1.0/copilot/admin/settings/limitedMode`, delegated `CopilotSettings-LimitedMode.Read`; Global Reader is enough). On for the members of one Microsoft Entra group (the group ID is in the evidence), or off, which is the default, with a "Recommended" action. Limited mode applies only to the members of that group.
  - **Do (optional):** decide whether Copilot in Teams meetings may answer prompts that infer emotions, behavior or judgments about people. A Global Administrator can turn on limited mode for a Microsoft Entra group. Shown only when limited mode is off.
  - **Why:** Limited mode stops Copilot in Teams meetings from answering prompts that infer emotions, behavior or judgments about people, so decide which people it should apply to.
  - **Learn:** [copilotAdminLimitedMode resource type](https://learn.microsoft.com/en-us/microsoft-365/copilot/extensibility/api/admin-settings/resources/copilotadminlimitedmode); [Manage Teams meeting transcription](https://learn.microsoft.com/en-us/microsoftteams/copilot-teams-transcription); [Configure Microsoft Copilot settings in the Microsoft 365 admin center](https://learn.microsoft.com/en-us/copilot/implement/configure-copilot-admin-center)
- **2.3** **Microsoft Copilot enhanced personalization (memory)**
  - **Rated:** Informational. Reads `GET /beta/copilot/settings/people/enhancedpersonalization` (delegated `PeopleSettings.Read.All`; both the plain answer and the `value`-wrapped answer that Microsoft Learn shows are accepted). Off for the organization, on but off for one Microsoft Entra group (the group ID is in the evidence), or on for everyone, which is the default, with a "Recommended" action. Copilot personalization and memory are in preview; when the control is off at the admin level, details inferred from chat history are deleted after 30 days.
  - **Do (optional):** decide on purpose whether Copilot may personalize responses and remember details about users. It is on by default; a tenant administrator can turn it off for the organization or for a group with the enhanced personalization control. Shown only when it is on for everyone.
  - **Why:** Memory lets Copilot remember details about people and use them in later answers, so decide on purpose whether it is on for everyone, for a group or for no one.
  - **Learn:** [Manage Copilot personalization and memory](https://learn.microsoft.com/en-us/copilot/manage/copilot-personalization-memory); [Enhanced personalization control overview](https://learn.microsoft.com/en-us/graph/control-enhanced-personalization-privacy); [Configure Microsoft Copilot settings in the Microsoft 365 admin center](https://learn.microsoft.com/en-us/copilot/implement/configure-copilot-admin-center)
- **2.3** **Microsoft 365 Copilot admin settings**
  - **Rated:** Not verified. None of the seven Microsoft 365 Copilot admin setting reads (the five Cloud Policy settings, limited mode and enhanced personalization) succeeded, so this one finding stands for all of them. When some reads work, each failed setting is Not verified under its own title, except that five Cloud Policy reads that all fail the same way are one finding (the next entry). Medium severity, so it never appears under Fix these first.
  - **Do:** For a 401 or 403, give the sign-in the delegated permissions `CopilotPolicySettings.Read`, `CopilotSettings-LimitedMode.Read` and `PeopleSettings.Read.All` with admin consent and a role such as AI Administrator or Global Reader (the default sign-in client may not carry them, so supply your own app registration with `-ClientId`), or skip these checks with `-SkipM365Copilot`. For other failures the Detail shows what the service returned, and each setting can be checked in the Microsoft 365 admin center.
  - **Learn:** [Configure Microsoft Copilot settings in the Microsoft 365 admin center](https://learn.microsoft.com/en-us/copilot/implement/configure-copilot-admin-center); [Get copilotPolicySetting](https://learn.microsoft.com/en-us/microsoft-365/copilot/extensibility/api/admin-settings/copilotpolicysetting-get)
- **2.3** **Microsoft 365 Copilot Cloud Policy settings**
  - **Rated:** Not verified. All five Cloud Policy reads (web search, image generation, the open file, Copilot Chat pinning and Admin Copilot) failed with the same HTTP status while limited mode or enhanced personalization could still be read, so this one finding stands for the five instead of repeating one error five times. Also covers 9.6, because web search is one of the five. Medium severity, so it never appears under Fix these first. When only some of the five fail, or they fail in different ways, each failed setting is Not verified under its own title.
  - **Do:** For a 401 or 403, give the sign-in the delegated permission `CopilotPolicySettings.Read` with admin consent and a role such as AI Administrator or Global Reader (the default sign-in client may not carry it, so supply your own app registration with `-ClientId`), or skip these checks with `-SkipM365Copilot`. For HTTP 422 (settings that a group-level Cloud Policy configures) or HTTP 502 (more group-level policies than the preview endpoint supports), check the five settings in the Microsoft 365 Apps admin center (Cloud Policy), because the endpoint cannot read them.
  - **Learn:** [Configure Microsoft Copilot settings in the Microsoft 365 admin center](https://learn.microsoft.com/en-us/copilot/implement/configure-copilot-admin-center); [Get copilotPolicySetting](https://learn.microsoft.com/en-us/microsoft-365/copilot/extensibility/api/admin-settings/copilotpolicysetting-get)
- **2.3** **Microsoft 365 Copilot in Teams meetings and calls (policies)**
  - **Rated:** Only with `-UseAdminModules`. Informational. Reads the `Copilot` value of every Teams meeting policy (`Get-CsTeamsMeetingPolicy`) and calling policy (`Get-CsTeamsCallingPolicy`) through the MicrosoftTeams module, and shows the Global policy of each kind and the other policies counted by value (`Enabled`, `EnabledWithTranscript`, `EnabledWithTranscriptDefaultOn`, `Disabled`). In a meeting policy, `Disabled` makes Copilot off by default while organizers can still turn it on for a meeting (Microsoft Learn). The module must be connected to the tenant under review: the script checks `Get-CsTenant`, reuses a matching session or signs in with `Connect-MicrosoftTeams -TenantId`, and treats another tenant, an unknown tenant of the review (checked before any sign-in prompt), a missing module or a module too old to return `Copilot` as Not verified (Medium severity, so it stays out of Fix these first). A module can return the value for one kind of policy and not the other, so each kind is counted: when some policies carry no `Copilot` value, the finding says which, is labeled Sample and adds a limitation, and a kind that returned no policies at all is reported as "none returned".
  - **Do:** No action; informational.
  - **Learn:** [Manage Teams meeting transcription](https://learn.microsoft.com/en-us/microsoftteams/copilot-teams-transcription); [Manage Microsoft Copilot in Teams calls](https://learn.microsoft.com/en-us/microsoftteams/copilot-teams-calling-transcription)
- **2.4** **Environment creation limited to admins**
  - **Rated:** High. Pass when `disableEnvironmentCreationByNonAdminUsers` is true, otherwise Fail. The documented service default is assumed when the tenant does not return the key.
  - **Do:** Set "Who can create production and sandbox environments" to Only specific admins in PPAC > Settings.
  - **Why:** Uncontrolled environment creation produces sprawl outside data policies, ownership and monitoring.
  - **Learn:** [Control who can create and manage environments](https://learn.microsoft.com/en-us/power-platform/admin/control-environment-creation); [Tenant settings](https://learn.microsoft.com/en-us/power-platform/admin/tenant-settings); [Develop a tenant environment strategy](https://learn.microsoft.com/en-us/power-platform/guidance/adoption/environment-strategy)
- **2.4** **Trial environment creation limited to admins**
  - **Rated:** High. Pass when `disableTrialEnvironmentCreationByNonAdminUsers` is true, otherwise Fail.
  - **Do:** Restrict trial environment creation to admins to prevent unmanaged shadow environments.
  - **Why:** Uncontrolled environment creation produces sprawl outside data policies, ownership and monitoring.
  - **Learn:** [Control who can create and manage environments](https://learn.microsoft.com/en-us/power-platform/admin/control-environment-creation); [Tenant settings](https://learn.microsoft.com/en-us/power-platform/admin/tenant-settings); [Develop a tenant environment strategy](https://learn.microsoft.com/en-us/power-platform/guidance/adoption/environment-strategy)
- **2.4** **Developer environment creation limited to admins**
  - **Rated:** Medium. Pass when `powerPlatform.governance.disableDeveloperEnvironmentCreationByNonAdminUsers` is true, otherwise Fail.
  - **Do:** Restrict developer environment creation if default environment routing is not used.
  - **Why:** Uncontrolled environment creation produces sprawl outside data policies, ownership and monitoring.
  - **Learn:** [Control who can create and manage environments](https://learn.microsoft.com/en-us/power-platform/admin/control-environment-creation); [Tenant settings](https://learn.microsoft.com/en-us/power-platform/admin/tenant-settings); [Develop a tenant environment strategy](https://learn.microsoft.com/en-us/power-platform/guidance/adoption/environment-strategy)
- **2.4** **Environments created by non-admins in the last 90 days**
  - **Rated:** High. Warning when an environment (other than the default) created in the last 90 days was created by a user who does not currently hold an active Global, Power Platform or Dynamics 365 Administrator assignment (an admin who is only PIM-eligible and has not activated the role is listed too); otherwise Pass.
  - **Do:** Restrict environment creation to admins and route new environments through your request process; investigate how these were created.
  - **Why:** Uncontrolled environment creation produces sprawl outside data policies, ownership and monitoring.
  - **Learn:** [Control who can create and manage environments](https://learn.microsoft.com/en-us/power-platform/admin/control-environment-creation); [Tenant settings](https://learn.microsoft.com/en-us/power-platform/admin/tenant-settings); [Develop a tenant environment strategy](https://learn.microsoft.com/en-us/power-platform/guidance/adoption/environment-strategy)
- **2.5** **Tenant isolation enabled**
  - **Rated:** Fail when tenant isolation is off; Pass when on (with the number of allow-listed tenants); Info when the policy cannot be interpreted.
  - **Do:** Turn on tenant isolation and allow-list only required tenants (PPAC > Security > Identity and access).
  - **Why:** Without tenant isolation, connectors can move data to and from other tenants outside your control.
  - **Learn:** [Restrict cross-tenant inbound and outbound access](https://learn.microsoft.com/en-us/power-platform/admin/cross-tenant-restrictions); [Tenant settings](https://learn.microsoft.com/en-us/power-platform/admin/tenant-settings)
- **2.5** **Cross-tenant connections observed**
  - **Rated:** Warning when the latest cross-tenant connection report lists connections; Pass when it lists none; Info when no report has been generated yet.
  - **Do:** Review each tenant; if not required, enable tenant isolation and block it.
  - **Why:** Without tenant isolation, connectors can move data to and from other tenants outside your control.
  - **Learn:** [Restrict cross-tenant inbound and outbound access](https://learn.microsoft.com/en-us/power-platform/admin/cross-tenant-restrictions); [Tenant settings](https://learn.microsoft.com/en-us/power-platform/admin/tenant-settings)
- **2.6** **Advisor recommendation: `<scenario>`**
  - **Rated:** One finding per Advisor scenario. Warning when the scenario lists resources; Pass when it lists none. Advisor covers managed environments only. A tenant-level recommendation has no resource list (the resources call answers HTTP 400 `does not support resource listing`); it keeps its finding, which points to the Actions page, and is not counted as a failed call, in the console or in Data collection health (`api-log.csv` still lists the call with its HTTP 400 and the service message, and `run-summary.json` counts it in `Api.Expected`).
  - **Do:** Open the Actions page in PPAC and remediate the listed resources (managed environments only).
  - **Why:** Advisor already detected these exposures (broad sharing, idle assets, heavily used apps in the default environment), so they are cheap to confirm and fix.
  - **Learn:** [Actions overview (Advisor recommendations)](https://learn.microsoft.com/en-us/power-platform/admin/power-platform-advisor); [Managed Environments overview](https://learn.microsoft.com/en-us/power-platform/admin/managed-environment-overview)

### 3. Environments and Managed Environments

*Why this area matters:* Environments are the security, data and lifecycle boundary for Power Platform and Copilot Studio. Weak separation means weak controls everywhere else.

- **3.1** **Default environment hardening**
  - **Rated:** Critical. Warning when the default environment holds more than 25 apps, flows, agents and sites (`-DefaultEnvironmentAssetWarnThreshold`); Info (recommended, never a gap) when it holds fewer but is not a managed environment; otherwise Pass. A Warning lists the apps, flows, agents and sites in the default environment as evidence (up to `-EvidenceRowLimit`).
  - **Do:** Move business-critical apps, flows and agents out of the default environment into governed environments. If it is not managed, also consider Managed Environments on it: add sharing limits, a restrictive data policy and maker welcome content. Each customer decides how far to roll Managed Environments out.
  - **Why:** Every licensed user can build in the default environment, so unless it is hardened it becomes where shadow apps and data pile up.
  - **Learn:** [Secure the default environment](https://learn.microsoft.com/en-us/power-platform/guidance/adoption/secure-default-environment); [Develop a tenant environment strategy](https://learn.microsoft.com/en-us/power-platform/guidance/adoption/environment-strategy); [Environment routing](https://learn.microsoft.com/en-us/power-platform/admin/default-environment-routing)
- **3.1** **Default environment renamed to state its purpose**
  - **Rated:** Medium. Warning when the name still ends with "(default)".
  - **Do:** Rename to something like "Personal Productivity" to communicate intent.
  - **Why:** Every licensed user can build in the default environment, so unless it is hardened it becomes where shadow apps and data pile up.
  - **Learn:** [Secure the default environment](https://learn.microsoft.com/en-us/power-platform/guidance/adoption/secure-default-environment); [Develop a tenant environment strategy](https://learn.microsoft.com/en-us/power-platform/guidance/adoption/environment-strategy); [Environment routing](https://learn.microsoft.com/en-us/power-platform/admin/default-environment-routing)
- **3.2** **Environment inventory**
  - **Rated:** Informational. Environments by type, with security group, state, geography, retention and asset counts.
  - **Do:** No action; informational.
  - **Learn:** [Power Platform environments overview](https://learn.microsoft.com/en-us/power-platform/admin/environments-overview); [Power Platform inventory](https://learn.microsoft.com/en-us/power-platform/admin/power-platform-inventory)
- **3.3** **Makers and customizers holding build roles in production**
  - **Rated:** High. Warning when any user holds Environment Maker or System Customizer in a production environment, directly or through a team; otherwise Pass. The list includes enabled, interactive members of the teams that hold these roles (the evidence shows whether each came through the user or a team). Pass needs the team data too: when teams or their members cannot be read in full in a production environment the result is Not verified instead.
  - **Do:** Remove build roles from production, including from teams; makers should work in development environments and deploy through pipelines.
  - **Why:** Build roles in production let people change live apps outside change control; makers should build in development and deploy through pipelines.
  - **Learn:** [Security roles for Dataverse](https://learn.microsoft.com/en-us/power-platform/admin/database-security); [Solution concepts for ALM](https://learn.microsoft.com/en-us/power-platform/alm/solution-concepts-alm); [Pipelines in Power Platform](https://learn.microsoft.com/en-us/power-platform/alm/pipelines)
- **3.4** **Managed Environments coverage**
  - **Rated:** Informational and never scored (Low). How far to roll Managed Environments out is each customer's decision, so the finding reports coverage and the unmanaged production, default and other environments.
  - **Do (optional):** consider Managed Environments for production, default and other environments that hold business-critical assets. How far to roll it out is each customer's decision (PPAC > Security > Overview > Turn on environment management).
  - **Why:** Managed Environments adds sharing limits, usage insights and solution checks. It is a recommendation, and each customer decides how far to roll it out.
  - **Learn:** [Managed Environments overview](https://learn.microsoft.com/en-us/power-platform/admin/managed-environment-overview); [Enable Managed Environments](https://learn.microsoft.com/en-us/power-platform/admin/managed-environment-enable); [Develop a tenant environment strategy](https://learn.microsoft.com/en-us/power-platform/guidance/adoption/environment-strategy)
- **3.5** **Unmanaged developer environments (deprecation)**
  - **Rated:** Critical. Fail when any unmanaged developer environment exists (Microsoft documents a deadline, default 15 Dec 2026, set with `-DeveloperEnvironmentDeadline`); otherwise Pass.
  - **Do:** Enable Managed Environments on developer environments you want to keep, or delete them. Confirm the latest date on Microsoft Learn (Managed environments overview).
  - **Why:** Microsoft documents a deprecation for unmanaged developer environments, so ones you want to keep need a plan before the deadline.
  - **Learn:** [Managed Environments overview](https://learn.microsoft.com/en-us/power-platform/admin/managed-environment-overview); [Enable Managed Environments](https://learn.microsoft.com/en-us/power-platform/admin/managed-environment-enable); [Develop a tenant environment strategy](https://learn.microsoft.com/en-us/power-platform/guidance/adoption/environment-strategy)
- **3.6** **Default environment routing enabled**
  - **Rated:** High. Pass when `powerPlatform.governance.enableDefaultEnvironmentRouting` is true, otherwise Info (recommended, never a gap): environment routing is a premium governance feature that needs Managed Environments.
  - **Do (optional):** enable environment routing so new makers build in a personal developer environment rather than the shared default environment.
  - **Why:** Environment routing sends new makers to their own governed developer environments instead of the shared default environment.
  - **Learn:** [Environment routing](https://learn.microsoft.com/en-us/power-platform/admin/default-environment-routing); [Secure the default environment](https://learn.microsoft.com/en-us/power-platform/guidance/adoption/secure-default-environment)
- **3.7** **Environment groups**
  - **Rated:** Warning when the tenant has no environment groups; otherwise Info with group and membership counts.
  - **Do:** Create environment groups per governance zone so sharing, solution-checker and maker-credential rules apply at scale.
  - **Why:** Grouping environments lets you apply rules in bulk and keep production separate from experimentation.
  - **Learn:** [Environment groups](https://learn.microsoft.com/en-us/power-platform/admin/environment-groups); [Rules for environment groups](https://learn.microsoft.com/en-us/power-platform/admin/environment-groups-rules)
- **3.7** **Environment group rule sets configured**
  - **Rated:** Informational. The rule sets returned by the governance API with their scope and rules.
  - **Do:** No action; informational.
  - **Learn:** [Environment groups](https://learn.microsoft.com/en-us/power-platform/admin/environment-groups); [Rules for environment groups](https://learn.microsoft.com/en-us/power-platform/admin/environment-groups-rules)
- **3.8** **Dataverse environments restricted to a security group**
  - **Rated:** Fail when a production or sandbox Dataverse environment has no security group; Warning when only a trial environment lacks one; otherwise Pass. Developer environments are not counted: they are for one person, and Microsoft's security group guidance covers other environment types.
  - **Do:** Associate an Entra security group with each Dataverse environment so only licensed, intended users can enter.
  - **Why:** A security group limits who can enter a Dataverse environment, so access is intentional rather than tenant-wide.
  - **Learn:** [Power Platform environments overview](https://learn.microsoft.com/en-us/power-platform/admin/environments-overview); [Control who can create and manage environments](https://learn.microsoft.com/en-us/power-platform/admin/control-environment-creation); [Develop a tenant environment strategy](https://learn.microsoft.com/en-us/power-platform/guidance/adoption/environment-strategy)
- **3.9** **Environment lifecycle (empty, trial, unhealthy)**
  - **Rated:** Warning when a production, sandbox or trial environment older than 90 days holds no apps, flows, agents or sites, or when any environment is not in the Ready state; otherwise Pass.
  - **Do:** Retire environments with no apps, flows or agents and investigate environments that are not Ready.
  - **Why:** Empty, trial or unhealthy environments use capacity and widen the attack surface without delivering value.
  - **Learn:** [Power Platform environments overview](https://learn.microsoft.com/en-us/power-platform/admin/environments-overview); [Control who can create and manage environments](https://learn.microsoft.com/en-us/power-platform/admin/control-environment-creation); [Develop a tenant environment strategy](https://learn.microsoft.com/en-us/power-platform/guidance/adoption/environment-strategy)
- **3.9** **Teams environments and environments in admin mode**
  - **Rated:** Warning when any environment is in admin mode; otherwise Info with the Dataverse for Teams environment count.
  - **Do:** Review Dataverse for Teams environments for upgrade or retirement, and confirm why any environment is left in admin mode.
  - **Why:** Empty, trial or unhealthy environments use capacity and widen the attack surface without delivering value.
  - **Learn:** [Power Platform environments overview](https://learn.microsoft.com/en-us/power-platform/admin/environments-overview); [Control who can create and manage environments](https://learn.microsoft.com/en-us/power-platform/admin/control-environment-creation); [Develop a tenant environment strategy](https://learn.microsoft.com/en-us/power-platform/guidance/adoption/environment-strategy)
- **3.9** **Assets in trial environments**
  - **Rated:** Medium. Warning when a trial (standard) environment holds apps, flows, agents or Power Pages sites; otherwise Pass. Trial (subscription-based) environments follow their subscription and are not counted. Microsoft documents that a standard trial environment is disabled and deleted after 30 days (one 30-day extension is allowed), that trials cannot be backed up, restored or copied, and that converting one to production keeps it.
  - **Do:** Convert a trial environment that holds work you want to keep to production, or export its apps and flows to a governed environment, before the trial ends. Delete the ones nobody needs.
  - **Why:** A standard trial environment is disabled and deleted after 30 days and cannot be backed up, so the apps, flows and agents built there are lost unless someone moves them.
  - **Learn:** [About trial environments](https://learn.microsoft.com/en-us/power-platform/admin/trial-environments); [Control who can create and manage environments](https://learn.microsoft.com/en-us/power-platform/admin/control-environment-creation); [Develop a tenant environment strategy](https://learn.microsoft.com/en-us/power-platform/guidance/adoption/environment-strategy)

## Data and identity

### 4. Data policies and connectors

*Why this area matters:* Data policies are the main preventive control against data exfiltration through connectors, HTTP calls, channels and knowledge sources.

- **4.1** **Data policy inventory**
  - **Rated:** Informational. Each data policy with scope, default group, connector counts per group and number of environments.
  - **Do:** No action; informational.
  - **Learn:** [Data policies](https://learn.microsoft.com/en-us/power-platform/admin/wp-data-loss-prevention); [Implement a data policy strategy](https://learn.microsoft.com/en-us/power-platform/guidance/adoption/dlp-strategy); [Connector classification](https://learn.microsoft.com/en-us/power-platform/admin/dlp-connector-classification)
- **4.1** **Tenant-level data policy exists**
  - **Rated:** Critical. Fail when no data policy applies to all environments (scope all, or all except some); otherwise Pass.
  - **Do:** Create a tenant-scoped baseline data policy; set the default connector group to Blocked where practical. Create a tenant-scoped baseline policy so new environments are covered automatically.
  - **Why:** Data policies stop business data from flowing to consumer or untrusted services, and a tenant baseline covers new environments automatically.
  - **Learn:** [Data policies](https://learn.microsoft.com/en-us/power-platform/admin/wp-data-loss-prevention); [Implement a data policy strategy](https://learn.microsoft.com/en-us/power-platform/guidance/adoption/dlp-strategy); [Connector classification](https://learn.microsoft.com/en-us/power-platform/admin/dlp-connector-classification)
- **4.2** **Consumer / external-service connectors in the Business group**
  - **Rated:** Critical, heuristic. Warning when connectors such as Dropbox, Google, Gmail, Twitter, Facebook, Instagram, LinkedIn, Box, FTP, SMTP, Outlook.com or WhatsApp are classified Business in any policy; otherwise Pass.
  - **Do:** Move consumer and external-service connectors out of the Business group, or block them.
  - **Why:** Consumer and external-service connectors in the Business group let business data flow to personal or untrusted services.
  - **Learn:** [Data policies](https://learn.microsoft.com/en-us/power-platform/admin/wp-data-loss-prevention); [Implement a data policy strategy](https://learn.microsoft.com/en-us/power-platform/guidance/adoption/dlp-strategy); [Connector classification](https://learn.microsoft.com/en-us/power-platform/admin/dlp-connector-classification)
- **4.3** **Default group for new connectors: `<policy>`**
  - **Rated:** One finding per tenant-scoped policy. Pass when the default group is Blocked, Warning when Non-business, Fail when Business.
  - **Do:** Set the default group to Blocked (at least for the default-environment policy) so new connectors stay unusable until reviewed.
  - **Why:** The default group decides how every new connector is treated, and Blocked or Non-business is the safer default.
  - **Learn:** [Data policies](https://learn.microsoft.com/en-us/power-platform/admin/wp-data-loss-prevention); [Implement a data policy strategy](https://learn.microsoft.com/en-us/power-platform/guidance/adoption/dlp-strategy); [Connector classification](https://learn.microsoft.com/en-us/power-platform/admin/dlp-connector-classification)
- **4.4** **Data policy applies to the default environment**
  - **Rated:** Critical. Fail when no data policy covers the default environment; otherwise Pass.
  - **Do:** Apply a restrictive data policy to the default environment.
  - **Why:** Data policies stop business data from flowing to consumer or untrusted services, and a tenant baseline covers new environments automatically.
  - **Learn:** [Data policies](https://learn.microsoft.com/en-us/power-platform/admin/wp-data-loss-prevention); [Implement a data policy strategy](https://learn.microsoft.com/en-us/power-platform/guidance/adoption/dlp-strategy); [Connector classification](https://learn.microsoft.com/en-us/power-platform/admin/dlp-connector-classification)
- **4.4** **Environments with no effective data policy**
  - **Rated:** High. Fail when a production, sandbox or default environment is covered by no data policy; Warning when only other environment types (developer, trial, Teams) are uncovered; otherwise Pass. A policy covers an environment when its scope is all environments, all environments except a list that does not name it, or a list (or a single environment) that names it. Not verified instead of a result when a policy has a scope or an environment list the script cannot read and an environment looks uncovered. Policies that the signed-in user cannot see are not counted, and a tenant administrator sees all of them.
  - **Do:** Cover every environment with a data policy: add the listed environments to a policy, or remove them from the exclusions of a tenant-wide policy. A policy for all environments except a short, reviewed list is the usual baseline.
  - **Why:** An environment that no data policy covers has no connector classification or blocking, so makers there can combine any connectors and send business data to any service.
  - **Learn:** [Implement a data policy strategy](https://learn.microsoft.com/en-us/power-platform/guidance/adoption/dlp-strategy); [Manage data policies](https://learn.microsoft.com/en-us/power-platform/admin/prevent-data-loss); [Data policies](https://learn.microsoft.com/en-us/power-platform/admin/wp-data-loss-prevention)
- **4.5** **Restrictive policy (blocked default or many blocked connectors) on default environment**
  - **Rated:** Warning when no policy that applies to the default environment blocks new connectors by default or blocks 50 or more connectors; otherwise Pass.
  - **Do:** Use advanced connector policies (managed) or block new connectors by default for the default environment.
  - **Why:** Data policies stop business data from flowing to consumer or untrusted services, and a tenant baseline covers new environments automatically.
  - **Learn:** [Data policies](https://learn.microsoft.com/en-us/power-platform/admin/wp-data-loss-prevention); [Implement a data policy strategy](https://learn.microsoft.com/en-us/power-platform/guidance/adoption/dlp-strategy); [Connector classification](https://learn.microsoft.com/en-us/power-platform/admin/dlp-connector-classification)
- **4.6** **HTTP connector blocked or endpoint-filtered**
  - **Rated:** Pass when the HTTP connector is Blocked in a tenant-scoped policy (explicitly, or because the policy's default group is Blocked and the connector is not listed), or when a tenant-scoped policy has HTTP endpoint filtering rules that end with Deny `*`; otherwise Warning. HTTP endpoint filtering rules are read only when the policy data includes them, so the Warning says to confirm in the policy rather than claiming no rules exist. Custom connector URL pattern rules are reported separately because they apply to custom connectors, not to the HTTP connector.
  - **Do:** Block the HTTP connector or configure connector endpoint filtering that ends with Deny * so agents and flows can only reach approved endpoints. If you already filter endpoints, confirm the rules in the data policy.
  - **Why:** The HTTP connector can send data to any endpoint, so block it or limit it to approved endpoints.
  - **Learn:** [Connector endpoint filtering](https://learn.microsoft.com/en-us/power-platform/admin/connector-endpoint-filtering); [Data policies](https://learn.microsoft.com/en-us/power-platform/admin/wp-data-loss-prevention); [Connector classification](https://learn.microsoft.com/en-us/power-platform/admin/dlp-connector-classification)
- **4.6** **Apps/flows using non-Microsoft or custom connectors**
  - **Rated:** Info when apps or flows use connectors published by someone other than Microsoft (includes custom connectors); otherwise Pass.
  - **Do:** Review custom connectors for authentication, ownership and endpoint restrictions.
  - **Why:** Custom and third-party connectors reach outside Microsoft services and need review for authentication and ownership.
  - **Learn:** [Data policies for custom connectors](https://learn.microsoft.com/en-us/power-platform/admin/dlp-custom-connector-parity); [Connector classification](https://learn.microsoft.com/en-us/power-platform/admin/dlp-connector-classification); [Data policies](https://learn.microsoft.com/en-us/power-platform/admin/wp-data-loss-prevention)
- **4.7** **Unauthenticated agent chat connector blocked by a tenant-scoped policy**
  - **Rated:** Critical. Pass when "Chat without Microsoft Entra ID authentication in Copilot Studio" is Blocked in a tenant-scoped policy (explicitly, or because the policy's default group is Blocked and the connector is not listed); otherwise Fail.
  - **Do:** Block "Chat without Microsoft Entra ID authentication in Copilot Studio" in a data policy so agents must authenticate users.
  - **Why:** The unauthenticated chat connector lets agents answer anyone who finds them, and blocking it enforces sign-in tenant-wide.
  - **Learn:** [Configure data policies for agents](https://learn.microsoft.com/en-us/microsoft-copilot-studio/admin-data-loss-prevention); [Connector classification](https://learn.microsoft.com/en-us/power-platform/admin/dlp-connector-classification); [Data policies](https://learn.microsoft.com/en-us/power-platform/admin/wp-data-loss-prevention)
- **4.8** **Copilot Studio channel, skill, trigger and telemetry connector classification**
  - **Rated:** Informational. How 11 Copilot Studio connectors (unauthenticated chat, HTTP, skills, event triggers, Application Insights, Direct Line, Facebook, WhatsApp, Omnichannel, SharePoint and Teams plus Microsoft 365 channels) are classified in each tenant-scoped policy.
  - **Do:** Block channels and capabilities you do not use. Direct Line channels are allowed by default.
  - **Why:** Classifying the connectors that agents use controls where agent data and triggers can flow.
  - **Learn:** [Configure data policies for agents](https://learn.microsoft.com/en-us/microsoft-copilot-studio/admin-data-loss-prevention); [Connector classification](https://learn.microsoft.com/en-us/power-platform/admin/dlp-connector-classification); [Data policies](https://learn.microsoft.com/en-us/power-platform/admin/wp-data-loss-prevention)
- **4.12** **Desktop flow data policy management enabled**
  - **Rated:** Medium. Pass when `powerPlatform.governance.policy.enableDesktopFlowDataPolicyManagement` is true, otherwise Fail.
  - **Do:** Enable desktop flow data policy management so RPA actions fall under data policies.
  - **Why:** Desktop flows can touch local apps and data, so data policies should cover them too.
  - **Learn:** [Data policies](https://learn.microsoft.com/en-us/power-platform/admin/wp-data-loss-prevention); [Implement a data policy strategy](https://learn.microsoft.com/en-us/power-platform/guidance/adoption/dlp-strategy); [Connector classification](https://learn.microsoft.com/en-us/power-platform/admin/dlp-connector-classification)

### 5. Identity and authentication

*Why this area matters:* Most incidents trace back to who an asset runs as and who can reach it: shared connections, maker credentials, anonymous access and orphaned owners.

- **5.1** **Conditional Access requires MFA for all apps or targets Power Platform**
  - **Rated:** Critical. Pass when an enabled policy requires MFA (or an authentication strength) for all users on all cloud apps, or on the Power Apps, Dataverse or Power Automate service apps; Warning when such policies exist but only for selected users or roles; Fail when none exist.
  - **Do:** Create Conditional Access policies (MFA, compliant device) covering makers, admins and agent end users. If MFA policies exist only for selected users or roles, extend them to all users or document who is intentionally excluded.
  - **Why:** MFA and Conditional Access protect makers, admins and agent users from stolen or phished credentials.
  - **Learn:** [Microsoft Entra Conditional Access overview](https://learn.microsoft.com/en-us/entra/identity/conditional-access/overview); [Conditional Access templates](https://learn.microsoft.com/en-us/entra/identity/conditional-access/concept-conditional-access-policy-common); [Power Platform security overview](https://learn.microsoft.com/en-us/power-platform/admin/security/security-overview)
- **5.1** **Conditional Access blocks legacy authentication**
  - **Rated:** Medium. Pass when enabled Conditional Access policies block access for all users and all cloud apps for both Exchange ActiveSync and other legacy client types (or for all client app types); otherwise Info. Optional and a customer decision. Never a gap: Microsoft Entra security defaults also block legacy authentication and are not read, so Info is not proof that legacy authentication is allowed. Not raised when the Conditional Access policies cannot be read (finding 5.1 is Not verified then). The evidence lists the blocking policies and how many users and groups each one excludes.
  - **Do (optional):** block legacy authentication with a Conditional Access policy (all users, all cloud apps, client apps Exchange ActiveSync and other clients, grant Block), or confirm that security defaults are on. Microsoft has also deprecated the legacy Office365 authentication type for Dataverse.
  - **Why:** Legacy authentication protocols cannot ask for multifactor authentication, so a guessed or stolen password is enough to sign in, which makes them a common route for password spray and credential stuffing.
  - **Learn:** [Block legacy authentication with Conditional Access](https://learn.microsoft.com/en-us/entra/identity/conditional-access/policy-block-legacy-authentication); [Use of Office365 authentication with Microsoft Dataverse](https://learn.microsoft.com/en-us/power-apps/developer/data-platform/authenticate-office365-deprecation); [Microsoft Entra Conditional Access overview](https://learn.microsoft.com/en-us/entra/identity/conditional-access/overview)
- **5.3** **Environment group rule: CopilotAuth**
  - **Rated:** Warning when no environment group rule set of this type exists; otherwise Pass.
  - **Do:** Configure the CopilotAuth rule on environment groups; it controls maker-provided credentials for agent tools.
  - **Why:** Authentication rules make sure every agent in the group requires users to sign in.
  - **Learn:** [Rules for environment groups](https://learn.microsoft.com/en-us/power-platform/admin/environment-groups-rules); [Configure user authentication](https://learn.microsoft.com/en-us/microsoft-copilot-studio/configuration-end-user-authentication)
- **5.4** **Application users holding System Administrator**
  - **Rated:** Critical. Warning when any application user holds System Administrator in a scanned environment; otherwise Pass.
  - **Do:** Replace with a least-privilege custom role; check each app registration for owners and secret or certificate expiry.
  - **Why:** Application users with System Administrator hold powerful non-interactive access that is easy to forget and hard to audit.
  - **Learn:** [Power Platform security overview](https://learn.microsoft.com/en-us/power-platform/admin/security/security-overview); [Security roles for Dataverse](https://learn.microsoft.com/en-us/power-platform/admin/database-security)
- **5.4** **Application users and the roles they hold**
  - **Rated:** Informational. Lists the application users (service principals) in each scanned environment with the roles each holds directly, including users that Microsoft creates for its own services. The System Administrator case is still rated by the Warning above. Roles given through a team are not listed. Up to 1,000 application users are read per environment.
  - **Do (optional):** confirm each enabled application user is still needed, give it a least-privilege role, and check its app registration owners and secret or certificate expiry in Microsoft Entra ID.
  - **Why:** Application users act without a person signing in, so each one that holds a role needs an owner, a reason and only the access it uses.
  - **Learn:** [Manage application users in the Power Platform admin center](https://learn.microsoft.com/en-us/power-platform/admin/manage-application-users); [Security roles for Dataverse](https://learn.microsoft.com/en-us/power-platform/admin/database-security); [Power Platform security overview](https://learn.microsoft.com/en-us/power-platform/admin/security/security-overview)
- **5.7** **Guests cannot create Power Apps**
  - **Rated:** High. Pass when `powerPlatform.powerApps.enableGuestsToMake` is false, otherwise Fail.
  - **Do:** Keep enableGuestsToMake false unless a reviewed business case exists.
  - **Why:** Guest users can reach business data, so each one should be intentional and reviewed.
  - **Learn:** [Power Platform security overview](https://learn.microsoft.com/en-us/power-platform/admin/security/security-overview); [Security roles for Dataverse](https://learn.microsoft.com/en-us/power-platform/admin/database-security)
- **5.7** **Guest access to Dataverse restricted per environment**
  - **Rated:** Medium. Warning when guest access is allowed in a production or default environment; Info when it is allowed only in other environments (a supported pattern for partner collaboration); Pass when it is restricted everywhere that was read. Reads `restrictGuestUserAccess`.
  - **Do (optional):** restrict guest access to Dataverse in production and default environments unless guests need it there (PPAC > Security > Identity and access > Guest access). Allowing it in development or test environments for partner collaboration is a supported pattern.
  - **Why:** Restricting guest access keeps external B2B users out of Dataverse data and apps in that environment, which matters most in production.
  - **Learn:** [Control guest access in Power Platform environments](https://learn.microsoft.com/en-us/power-platform/admin/security/guest-access); [Identity and access management](https://learn.microsoft.com/en-us/power-platform/admin/security/identity-access-management)
- **5.7** **Guest users present in Dataverse environments**
  - **Rated:** High. Warning when enabled guest users exist in production, default or sandbox environments (up to 200 per environment are read); otherwise Pass.
  - **Do:** Review guest access with the business owner and restrict guest access on the environment.
  - **Why:** Guest users can reach business data, so each one should be intentional and reviewed.
  - **Learn:** [Power Platform security overview](https://learn.microsoft.com/en-us/power-platform/admin/security/security-overview); [Security roles for Dataverse](https://learn.microsoft.com/en-us/power-platform/admin/database-security)
- **5.8** **Orphaned `<apps, flows, agents or assets>` (owner deleted or disabled)**
  - **Rated:** Fail when an owner is a deleted or disabled account (looked up in Microsoft Entra ID); otherwise Pass. One root cause is reported in four findings (5.8 for all assets, 7.4 apps, 8.1 flows, 9.9 agents) and counted once in "Fix these first". The flow finding (8.1) shows this Why instead: Flows owned by deleted or disabled accounts can fail or keep running with no one accountable.
  - **Do:** Reassign ownership (PPAC, Reassign Copilot Agent API, or admin cmdlets) and add a leaver step to offboarding.
  - **Why:** Assets owned by deleted or disabled people have no one accountable and often keep running with stale connections.
  - **Learn:** [Power Platform inventory](https://learn.microsoft.com/en-us/power-platform/admin/power-platform-inventory); [Power Platform inventory API](https://learn.microsoft.com/en-us/power-platform/admin/inventory-api); [Quarantine agents with the Power Platform API](https://learn.microsoft.com/en-us/microsoft-copilot-studio/admin-api-quarantine)
- **5.8** **Orphaned assets by risk**
  - **Rated:** Informational (Pass when no asset has a deleted or disabled owner). Ranks the orphaned assets that the four findings above list. High: used in the last 30 days, or an agent shared with the entire tenant. Medium: used in the last 90 days, or a published agent. Low: the rest. Not rated when the usage table was not read and no agent signal applies. Last use comes from the inventory usage table, which Microsoft Learn does not document, so this is a heuristic. This script cannot see whether a flow is turned on or whether an app is shared with everyone, so those two signals are not used and a risk can be understated. Owners that are system accounts (00000000-0000-0000-0000-...) are left out and counted. The orphan findings above keep their own rating and are unchanged.
  - **Do:** Reassign the High risk assets first, then the Medium ones: they are in use or reach everyone, so a broken connection or an unanswered question has an effect now. Shown only when there are High risk assets.
  - **Why:** Orphaned assets that are in use or reach everyone do the most damage when nobody can fix them, so reassigning those first limits the harm while the rest of the clean-up takes time.
  - **Learn:** [Power Platform inventory](https://learn.microsoft.com/en-us/power-platform/admin/power-platform-inventory); [Power Platform inventory API](https://learn.microsoft.com/en-us/power-platform/admin/inventory-api); [Quarantine agents with the Power Platform API](https://learn.microsoft.com/en-us/microsoft-copilot-studio/admin-api-quarantine)
- **5.10** **Environment variables that may hold secrets as plain text (heuristic)**
  - **Rated:** High, heuristic. Info when an environment variable definition has a name that suggests a secret (password, secret, token, key, connection string and similar) but is not the Secret type; Pass when none does. A name that ends in a word like endpoint, URL, ID or name (for example "Token Endpoint") describes where a secret lives rather than the secret, so it is not listed. Names and types only: values are never read, so a name can match without any secret being stored, and a secret stored under a harmless name is not found.
  - **Do (optional):** check these variables and move any real secret to a Secret type variable backed by Azure Key Vault, then rotate the value that was stored as plain text.
  - **Why:** A secret stored as plain text in an environment variable can be read by anyone who can see the variable or export the solution, and it is hard to rotate.
  - **Learn:** [Environment variables for Azure Key Vault secrets](https://learn.microsoft.com/en-us/power-apps/maker/data-platform/environmentvariables-azure-key-vault-secrets); [Recommendations for protecting application secrets](https://learn.microsoft.com/en-us/power-platform/well-architected/security/application-secrets)

### 6. Dataverse and data protection

*Why this area matters:* Dataverse holds business data and, for Copilot Studio, agent definitions and conversation transcripts. Its security roles and environment controls decide who can read or change them.

*How team counts work.* A role given to a team reaches every member, so the administrator, maker and transcript viewer findings count people who hold a role through a team, and the 6.2 findings count teams and members. Counts are the people recorded in Dataverse and what the signed-in user can read. A Microsoft Entra group team lists only people who have signed in to the environment, so it can be smaller than the group, and it can still list a person removed from the group until their next sign-in. Access teams are created per record, so they are only counted. A count marked with a plus sign (for example `5000+`) is a lower bound. When teams or their members cannot be read in full, a result that would be Pass is reported as Not verified instead, and a Fail or Warning says "at least".

- **6.1** **Interactive System Administrators per environment**
  - **Rated:** Critical. Fail above 10 interactive System Administrators in any scanned environment, Warning above 5, otherwise Pass. The count is per person and includes enabled, interactive members of teams that hold System Administrator (counted once); the evidence shows whether each administrator came through the user or a team. Not verified instead of Pass when teams or their members cannot be read in full, and "at least" is added to a Fail or Warning then. Not verified when the role members cannot be read in any accessible environment. These thresholds are this script's own; the Power Platform admin center administrator privileges recommendation (managed environments, preview) currently lists environments with more than 20.
  - **Do:** Replace System Administrator with least-privilege custom roles and review who holds the role in each environment listed in the evidence, including the teams that hold it.
  - **Why:** Many System Administrators means many people who can read all data and change security, so least privilege reduces risk.
  - **Learn:** [Security roles for Dataverse](https://learn.microsoft.com/en-us/power-platform/admin/database-security); [Power Platform security overview](https://learn.microsoft.com/en-us/power-platform/admin/security/security-overview)
- **6.2** **Dataverse team counts by environment**
  - **Rated:** Informational. For each environment: owner teams (not counting the default team), Microsoft Entra security group teams, Microsoft 365 group teams, access teams, default teams, total team memberships, teams with no members and the largest team. Not verified when teams cannot be read in any accessible environment. A list capped by `-MaxTeamsPerEnvironment` is labeled Sample and its counts carry a plus sign.
  - **Do:** No action; informational.
  - **Why:** Teams hand roles to many people at once, so how many teams exist, how large they are and which ones are empty shows where access is granted in bulk.
  - **Learn:** [Teams in Dataverse](https://learn.microsoft.com/en-us/power-platform/admin/manage-teams); [Manage group teams](https://learn.microsoft.com/en-us/power-platform/admin/manage-group-teams); [Access Teams and Owner Teams for Record Sharing](https://learn.microsoft.com/en-us/power-apps/developer/data-platform/use-access-teams-owner-teams-collaborate-share-information)
- **6.2** **Dataverse team membership counts by team**
  - **Rated:** Informational. One row per owner or group team with its member count, team type, whether a group team includes guests, the admin, maker and transcript roles it holds, its business unit, its administrator (marked when that is a person whose account is disabled; the built-in SYSTEM and INTEGRATION accounts and application users are never marked), whether it is the default team and the Microsoft Entra group ID. Largest teams first. Not verified when teams cannot be read in any accessible environment.
  - **Do (optional):** review teams with no members or a disabled administrator, and remove the ones that are no longer used.
  - **Why:** Teams hand roles to many people at once, so how many teams exist, how large they are and which ones are empty shows where access is granted in bulk.
  - **Learn:** [Teams in Dataverse](https://learn.microsoft.com/en-us/power-platform/admin/manage-teams); [Manage group teams](https://learn.microsoft.com/en-us/power-platform/admin/manage-group-teams); [Access Teams and Owner Teams for Record Sharing](https://learn.microsoft.com/en-us/power-apps/developer/data-platform/use-access-teams-owner-teams-collaborate-share-information)
- **6.2** **Teams that hold administrator or build roles**
  - **Rated:** High. Administrator roles are System Administrator and System Customizer; build roles are Environment Maker, Bot Contributor and Bot Author. Fail when the default team of a business unit holds System Administrator in a production or default environment. Warning when the default team holds System Administrator elsewhere or holds System Customizer in a production or default environment or a build role in production, or when a team with an enabled guest among its members holds an administrator role in a production or default environment or a build role in production. Any other team that holds one of these roles is listed as Info for review. Pass when no team holds them, or Not verified instead when the roles of teams cannot be read in an accessible environment. Guests are found from the first 200 enabled guest users of each environment. Also covers 6.1.
  - **Do:** Remove the administrator or build role from the default team and from teams that include guests. Give these roles to named teams with a small, reviewed membership and keep guest accounts out of them.
  - **Why:** A role given to a team reaches every member, so an administrator or build role on a default team or on a team with guests grants far more access than it appears to.
  - **Learn:** [Manage group teams](https://learn.microsoft.com/en-us/power-platform/admin/manage-group-teams); [Teams in Dataverse](https://learn.microsoft.com/en-us/power-platform/admin/manage-teams); [Security roles and privileges for Dataverse](https://learn.microsoft.com/en-us/power-platform/admin/security-roles-privileges)
- **6.2** **Business unit structure**
  - **Rated:** Informational. Business units per environment with their parent, level, whether they are disabled, the enabled interactive users and the owner and group teams in each; the value counts production environments that have only the root business unit. Not verified when business units cannot be read in any accessible environment.
  - **Do:** No action; informational.
  - **Why:** Business units are the data boundary in Dataverse, so their structure shows how well records are separated between parts of the organization.
  - **Learn:** [Create or edit business units](https://learn.microsoft.com/en-us/power-platform/admin/create-edit-business-units); [Ownership-based security in Microsoft Dataverse](https://learn.microsoft.com/en-us/power-platform/admin/wp-security-cds)
- **6.3** **Column security profiles and secured columns**
  - **Rated:** Informational. Column security profiles per environment with the columns and tables each protects and the users and teams that are members. The script cannot tell which columns hold sensitive data, so it reports what is protected and leaves the judgment to you. Not verified when profiles cannot be read in any accessible environment.
  - **Do (optional):** if production tables hold personal, financial or health data, protect those columns with column security profiles and give each profile a small, reviewed membership.
  - **Why:** Column security keeps sensitive columns, such as personal or financial data, hidden from people who can otherwise see the rest of the record.
  - **Learn:** [Column-level security](https://learn.microsoft.com/en-us/power-platform/admin/field-level-security); [Security roles for Dataverse](https://learn.microsoft.com/en-us/power-platform/admin/database-security)
- **6.4** **Dataverse auditing enabled**
  - **Rated:** Fail when auditing is off in any scanned environment; otherwise Pass.
  - **Do:** Turn on auditing and define retention (environment Settings > Audit settings).
  - **Why:** Auditing is the evidence trail for who accessed or changed data, and it has to be on before an incident happens.
  - **Learn:** [Manage Dataverse auditing](https://learn.microsoft.com/en-us/power-platform/admin/manage-dataverse-auditing); [View admin activity logs in Microsoft Purview](https://learn.microsoft.com/en-us/power-platform/admin/activity-logging-auditing/activity-logs-power-platform-admin)
- **6.4** **Dataverse audit retention and access logging**
  - **Rated:** Informational. For each scanned environment: whether auditing, user access logging and read logging are on, and the audit retention period (forever, a number of days, or not set when the environment stores no period and the platform default applies). How long audit data is kept is each customer's decision, so this is never a gap. Also covers 16.3.
  - **Do (optional):** in production environments, check that the audit retention period matches your policy and consider turning on user access logging, so sign-ins and changes to sensitive data can be traced. Shown when a production environment has auditing on but access logging off, or keeps audit data for less than a year.
  - **Why:** How long audit data is kept decides whether you can investigate an incident that is found months later.
  - **Learn:** [Manage Dataverse auditing](https://learn.microsoft.com/en-us/power-platform/admin/manage-dataverse-auditing); [View admin activity logs in Microsoft Purview](https://learn.microsoft.com/en-us/power-platform/admin/activity-logging-auditing/activity-logs-power-platform-admin)
- **6.5** **Conversation transcript retention**
  - **Rated:** Critical. Warning when an environment holds transcripts older than 365 days; otherwise Info. Counts are capped at 5,000 by the API. The evidence adds a `DeletionJob` column from the recurring bulk delete jobs that target conversation transcripts: their state, what they delete (for example records older than 6 months) and when they run next, `No recurring job found`, or `Not read`. A job that exists is not proof that it runs or removes everything. Also covers 16.3.
  - **Do:** Define and enforce transcript retention, restrict read access to the Conversation Transcript table and review for PII.
  - **Why:** Conversation transcripts can hold personal data, so retention and access should be limited to what the business needs.
  - **Learn:** [Control transcript access and retention](https://learn.microsoft.com/en-us/microsoft-copilot-studio/admin-transcript-controls); [Delete bulk records](https://learn.microsoft.com/en-us/power-platform/admin/delete-bulk-records)
- **6.5** **Who can read conversation transcripts (Bot Transcript Viewer role)**
  - **Rated:** Medium. Info when users or teams hold the role (listed as evidence, including group teams, with a `Members` column that counts the people recorded for each team); Pass when none do. System Administrators can also read every transcript (see 6.1).
  - **Do (optional):** keep this role to the people who review conversations, assign it through a group team, and review the membership regularly. Transcripts can hold personal data and anything users typed.
  - **Why:** Holders of this role can read conversation transcripts, which can contain personal data, so the group should stay small and reviewed.
  - **Learn:** [Control transcript access and retention](https://learn.microsoft.com/en-us/microsoft-copilot-studio/admin-transcript-controls); [Security roles for Dataverse](https://learn.microsoft.com/en-us/power-platform/admin/database-security)
- **6.6** **IP firewall on managed production environments**
  - **Rated:** Medium. Pass when the firewall is enforced in every managed production environment read; otherwise Info (audit-only counts as not yet enforced). Optional and a customer decision. Never a gap.
  - **Do (optional):** consider the IP firewall for managed production environments that hold sensitive data. Try it in a test environment, run audit-only in production for at least a week, then enforce it (PPAC > Security > Identity and access > IP firewall).
  - **Why:** The IP firewall rejects Dataverse requests, and replayed tokens, that come from outside the IP ranges you approve.
  - **Learn:** [IP firewall in Power Platform environments](https://learn.microsoft.com/en-us/power-platform/admin/ip-firewall); [Identity and access management](https://learn.microsoft.com/en-us/power-platform/admin/security/identity-access-management); [Managed Environments overview](https://learn.microsoft.com/en-us/power-platform/admin/managed-environment-overview)
- **6.6** **IP address-based cookie binding on managed production environments**
  - **Rated:** Medium. Pass when cookie binding is on in every managed production environment read; otherwise Info. Optional and a customer decision. Never a gap.
  - **Do (optional):** consider IP address-based cookie binding for managed production environments so a stolen session cookie cannot be replayed from another network (PPAC > environment > Settings > Product > Privacy + Security).
  - **Why:** Binding the session cookie to the sign-in IP address stops a stolen cookie from being replayed from another network.
  - **Learn:** [Safeguard Dataverse sessions with IP cookie binding](https://learn.microsoft.com/en-us/power-platform/admin/block-cookie-replay-attack); [Identity and access management](https://learn.microsoft.com/en-us/power-platform/admin/security/identity-access-management); [Managed Environments overview](https://learn.microsoft.com/en-us/power-platform/admin/managed-environment-overview)
- **6.6** **Content security policy enforced on production environments**
  - **Rated:** Medium. Pass when the policy is enforced for both model-driven and canvas apps in every production environment read; otherwise Info (report-only mode is counted separately). Optional and a customer decision. Never a gap.
  - **Do (optional):** enforce the content security policy in development and test, run report-only in production, then enforce it in production once no violations are reported (PPAC > environment > Settings > Product > Privacy + Security).
  - **Why:** A content security policy limits what scripts, frames and connections apps can use, which reduces cross-site scripting and clickjacking risk.
  - **Learn:** [Content security policy](https://learn.microsoft.com/en-us/power-platform/admin/content-security-policy); [Manage privacy and security settings](https://learn.microsoft.com/en-us/power-platform/admin/settings-privacy-security)
- **6.6** **Session expiration and inactivity timeout on production environments**
  - **Rated:** Medium. Pass when both a session length and an inactivity timeout are on in every production environment read; otherwise Info. Optional and a customer decision. Never a gap.
  - **Do (optional):** consider a session length and an inactivity timeout for production environments that hold sensitive data (PPAC > environment > Settings > Product > Privacy + Security).
  - **Why:** Session and inactivity timeouts limit how long an unattended or hijacked session stays usable.
  - **Learn:** [Security enhancements for user sessions and access management](https://learn.microsoft.com/en-us/power-platform/admin/user-session-management); [Manage privacy and security settings](https://learn.microsoft.com/en-us/power-platform/admin/settings-privacy-security)
- **6.6** **Storage Shared Access Signature (SAS) IP rule on production environments**
  - **Rated:** Low. Pass when the Storage SAS IP rule is on in every production environment that reports it; otherwise Info. Optional and a customer decision. Never a gap. Read from the environment management settings the script already requests (`enableIpBasedStorageAccessSignatureRule`, `ipBasedStorageAccessSignatureMode`, `allowedIpRangeForStorageAccessSignatures`); an environment that does not report the rule is left out, and when none reports it a limitation says the settings are not assessed. The evidence shows the mode as the service returns it (Microsoft documents four options, IP binding, IP firewall, both, or either, but not their numbers) and how many IP ranges are allowed, never the ranges.
  - **Do (optional):** consider the Storage SAS IP rule for production environments that hold sensitive data. Allow *.api.powerplatformusercontent.com first, prefer the IP firewall options when users sit behind NAT or proxies, and test in a non-production environment (PPAC > environment > Settings > Product > Privacy + Security).
  - **Why:** A storage access signature is a link that opens a file to whoever holds it, so limiting which IP addresses can use one stops a leaked link from working from another network.
  - **Learn:** [Storage Shared Access Signature (SAS) IP restriction](https://learn.microsoft.com/en-us/power-platform/admin/security/data-storage#storage-shared-access-signature-sas-ip-restriction); [Manage privacy and security settings](https://learn.microsoft.com/en-us/power-platform/admin/settings-privacy-security); [Identity and access management](https://learn.microsoft.com/en-us/power-platform/admin/security/identity-access-management)
- **6.6** **Storage SAS call logging in production environments**
  - **Rated:** Low. Pass when logging of SAS calls is on in every production environment that reports it; otherwise Info. Optional and a customer decision. Never a gap. Read from `loggingEnabledForIpBasedStorageAccessSignature` in the same environment management settings. Microsoft says Power Platform services were onboarding SAS call logging in 2024, so coverage can differ by service, and logging can be on without the SAS IP rule.
  - **Do (optional):** turn on logging of SAS calls for production environments so the creation and use of storage access tokens appears in Microsoft Purview audit (PPAC > environment > Settings > Product > Privacy + Security).
  - **Why:** Logging SAS calls to Microsoft Purview gives an audit trail of who created and used storage access links, which an investigation depends on.
  - **Learn:** [Storage Shared Access Signature (SAS) IP restriction](https://learn.microsoft.com/en-us/power-platform/admin/security/data-storage#storage-shared-access-signature-sas-ip-restriction); [View admin activity logs in Microsoft Purview](https://learn.microsoft.com/en-us/power-platform/admin/activity-logging-auditing/activity-logs-power-platform-admin)
- **6.7** **Virtual network (network injection) linked environments**
  - **Rated:** Informational. Environments with a network injection enterprise policy linked.
  - **Do:** No action; informational.
  - **Learn:** [Azure Virtual Network support](https://learn.microsoft.com/en-us/power-platform/admin/vnet-support-overview); [Power Platform security overview](https://learn.microsoft.com/en-us/power-platform/admin/security/security-overview)
- **6.8** **Customer-managed key linked environments**
  - **Rated:** Informational. Environments with an encryption enterprise policy linked.
  - **Do:** If regulated data requires CMK, confirm it covers Copilot Studio data and that key recovery is tested.
  - **Why:** Customer-managed keys give you control over the encryption keys protecting regulated data.
  - **Learn:** [Manage your customer-managed encryption key](https://learn.microsoft.com/en-us/power-platform/admin/customer-managed-key); [Power Platform security overview](https://learn.microsoft.com/en-us/power-platform/admin/security/security-overview)
- **6.9** **Production backup retention**
  - **Rated:** Warning when a production environment still uses the 7-day default retention (P7D); otherwise Pass.
  - **Do:** Extend backup retention (up to 28 days in managed environments) for production and take manual backups before changes.
  - **Why:** Longer backup retention gives you more recovery options after accidental deletion or corruption of production data.
  - **Learn:** [Back up and restore environments](https://learn.microsoft.com/en-us/power-platform/admin/backup-restore-environments); [Power Platform environments overview](https://learn.microsoft.com/en-us/power-platform/admin/environments-overview)

## Build platforms

### 7. Power Apps and Power Pages

*Why this area matters:* Apps are easy to build and easy to overshare. Risk concentrates in sharing scope, borrowed connections, personal ownership and exposed external sites.

- **7.1** **Share with Everyone disabled for Power Apps**
  - **Rated:** Critical. Pass when `powerPlatform.powerApps.disableShareWithEveryone` is true, otherwise Fail. Everyone includes guests.
  - **Do:** Keep Share with Everyone disabled (Everyone includes guests). Use security groups instead.
  - **Why:** Sharing with Everyone exposes apps and connections to the whole organization, including guests where allowed.
  - **Learn:** [Limit sharing in Managed Environments](https://learn.microsoft.com/en-us/power-platform/admin/managed-environment-sharing-limits); [Share a canvas app](https://learn.microsoft.com/en-us/power-apps/maker/canvas-apps/share-app); [Rules for environment groups](https://learn.microsoft.com/en-us/power-platform/admin/environment-groups-rules)
- **7.1** **Environment group rule: Sharing**
  - **Rated:** Warning when no environment group rule set of this type exists; otherwise Pass.
  - **Do:** Configure the Sharing rule on environment groups; it limits how broadly apps, flows and agents can be shared.
  - **Why:** Sharing with Everyone exposes apps and connections to the whole organization, including guests where allowed.
  - **Learn:** [Limit sharing in Managed Environments](https://learn.microsoft.com/en-us/power-platform/admin/managed-environment-sharing-limits); [Share a canvas app](https://learn.microsoft.com/en-us/power-apps/maker/canvas-apps/share-app); [Rules for environment groups](https://learn.microsoft.com/en-us/power-platform/admin/environment-groups-rules)
- **7.1** **Sharing limits on the default environment (canvas apps)**
  - **Rated:** Medium. Pass when the default environment is managed (and not in a group) and limits canvas app sharing (excludes security groups and/or caps individuals); otherwise Info. Only reported when the default environment is managed and assessed. Optional and a customer decision.
  - **Do (optional):** limit sharing in the default environment, for example exclude sharing with security groups and cap the number of individuals (the Microsoft example uses 20), so apps do not spread across the tenant unreviewed (PPAC > Environments > Edit Managed Environments > Limit sharing).
  - **Why:** Sharing limits keep apps in the default environment from spreading across the tenant without review.
  - **Learn:** [Limit sharing in Managed Environments](https://learn.microsoft.com/en-us/power-platform/admin/managed-environment-sharing-limits); [Secure the default environment](https://learn.microsoft.com/en-us/power-platform/guidance/adoption/secure-default-environment); [Implement reactive governance controls](https://learn.microsoft.com/en-us/power-platform/guidance/adoption/reactive-governance)
- **7.2** **Sharing connections with Everyone disabled**
  - **Rated:** High. Pass when `powerPlatform.powerApps.DisableConnectionSharingWithEveryone` is true, otherwise Fail.
  - **Do:** Set DisableConnectionSharingWithEveryone to true so makers cannot share a connection tenant-wide.
  - **Why:** Sharing with Everyone exposes apps and connections to the whole organization, including guests where allowed.
  - **Learn:** [Limit sharing in Managed Environments](https://learn.microsoft.com/en-us/power-platform/admin/managed-environment-sharing-limits); [Share a canvas app](https://learn.microsoft.com/en-us/power-apps/maker/canvas-apps/share-app); [Rules for environment groups](https://learn.microsoft.com/en-us/power-platform/admin/environment-groups-rules)
- **7.4** **Apps not modified for over `<N>` days**
  - **Rated:** Warning when any app has not been modified for more than 365 days (`-StaleDays`); otherwise Pass. Last-modified is only a proxy for dormancy.
  - **Do:** Archive or reassign dormant apps; they keep live connections and licenses.
  - **Why:** Unowned or long-unchanged apps keep live connections and access without anyone maintaining them.
  - **Learn:** [Power Platform inventory](https://learn.microsoft.com/en-us/power-platform/admin/power-platform-inventory); [Usage insights](https://learn.microsoft.com/en-us/power-platform/admin/managed-environment-usage-insights); [Managed Environments overview](https://learn.microsoft.com/en-us/power-platform/admin/managed-environment-overview)
- **7.5** **Code apps allowed in environments**
  - **Rated:** Informational. Environments whose settings allow Power Apps code apps.
  - **Do:** Allow code apps only in governed environments with a review process for custom code.
  - **Why:** Code apps run custom code outside the low-code guardrails, so they need review and an allow-list.
  - **Learn:** [Power Apps code apps](https://learn.microsoft.com/en-us/power-apps/developer/code-apps/overview); [Managed Environments overview](https://learn.microsoft.com/en-us/power-platform/admin/managed-environment-overview)
- **7.5** **Code apps present**
  - **Rated:** Warning whenever any code app exists in the inventory.
  - **Do:** Require code review and an allow-list for code apps and confirm they are only enabled in governed environments.
  - **Why:** Code apps run custom code outside the low-code guardrails, so they need review and an allow-list.
  - **Learn:** [Power Apps code apps](https://learn.microsoft.com/en-us/power-apps/developer/code-apps/overview); [Managed Environments overview](https://learn.microsoft.com/en-us/power-platform/admin/managed-environment-overview)
- **7.6** **Environment group rule: SolutionChecker**
  - **Rated:** Warning when no environment group rule set of this type exists; otherwise Pass.
  - **Do:** Configure the SolutionChecker rule on environment groups; it enforces solution checker on solution import.
  - **Why:** Solution checker finds security and quality issues before solutions reach production.
  - **Learn:** [Solution checker enforcement](https://learn.microsoft.com/en-us/power-platform/admin/managed-environment-solution-checker); [Solution concepts for ALM](https://learn.microsoft.com/en-us/power-platform/alm/solution-concepts-alm); [Rules for environment groups](https://learn.microsoft.com/en-us/power-platform/admin/environment-groups-rules)
- **7.6** **Solution checker enforcement on managed environments**
  - **Rated:** Medium. Pass when every assessed managed environment (outside groups) matches the Microsoft example settings (Block in production and default; Warn or Block in sandbox and developer); otherwise Info. Optional and a customer decision.
  - **Do (optional):** turn on solution checker enforcement in managed environments, Block in production and default and Warn in sandbox and developer, so solutions with high-severity issues are caught on import (PPAC > Environments > Edit Managed Environments > Solution checker).
  - **Why:** Enforcement turns solution checker from advice into a gate, so risky solutions are caught on import instead of in production.
  - **Learn:** [Solution checker enforcement](https://learn.microsoft.com/en-us/power-platform/admin/managed-environment-solution-checker); [Implement reactive governance controls](https://learn.microsoft.com/en-us/power-platform/guidance/adoption/reactive-governance); [Solution concepts for ALM](https://learn.microsoft.com/en-us/power-platform/alm/solution-concepts-alm)
- **7.9** **Power Pages site creation limited to admins**
  - **Rated:** High. Pass when `disablePortalsCreationByNonAdminUsers` is true, otherwise Fail.
  - **Do:** Restrict portal creation to admins so external-facing sites go through review.
  - **Why:** Anonymous Power Pages sites are exposed to the internet, so site visibility and table permissions must be deliberate.
  - **Learn:** [Power Pages security](https://learn.microsoft.com/en-us/power-pages/security/power-pages-security); [Site visibility in Power Pages](https://learn.microsoft.com/en-us/power-pages/security/site-visibility); [Power Pages security best practices](https://learn.microsoft.com/en-us/power-pages/security/security-best-practices)
- **7.9** **Public non-production Power Pages sites allowed**
  - **Rated:** Warning when any environment allows public non-production sites; otherwise Pass. Read from the environment management settings.
  - **Do:** Disallow public non-production sites to reduce unreviewed exposure.
  - **Why:** Anonymous Power Pages sites are exposed to the internet, so site visibility and table permissions must be deliberate.
  - **Learn:** [Power Pages security](https://learn.microsoft.com/en-us/power-pages/security/power-pages-security); [Site visibility in Power Pages](https://learn.microsoft.com/en-us/power-pages/security/site-visibility); [Power Pages security best practices](https://learn.microsoft.com/en-us/power-pages/security/security-best-practices)
- **7.9** **Power Pages sites allowing anonymous access**
  - **Rated:** Critical. Warning when a production site allows anonymous access; otherwise Pass.
  - **Do:** Review table permissions, web roles and form/list exposure on every anonymous site; enable WAF for production sites.
  - **Why:** Anonymous Power Pages sites are exposed to the internet, so site visibility and table permissions must be deliberate.
  - **Learn:** [Power Pages security](https://learn.microsoft.com/en-us/power-pages/security/power-pages-security); [Site visibility in Power Pages](https://learn.microsoft.com/en-us/power-pages/security/site-visibility); [Power Pages security best practices](https://learn.microsoft.com/en-us/power-pages/security/security-best-practices)

### 8. Power Automate

*Why this area matters:* Flows move data between systems with the identity that created the connection. Poorly scoped triggers, secrets in actions and orphaned owners create silent, high-impact risk.

- **8.1** **Flows living in the default environment**
  - **Rated:** Warning when more than 25 flows are in the default environment (`-DefaultEnvironmentAssetWarnThreshold`); otherwise Info. The evidence lists those flows (up to `-EvidenceRowLimit`).
  - **Do:** Move business-critical flows to solution-aware production environments with service identities.
  - **Why:** Business-critical flows in the default environment lack ownership, isolation and lifecycle control.
  - **Learn:** [Secure the default environment](https://learn.microsoft.com/en-us/power-platform/guidance/adoption/secure-default-environment); [Develop a tenant environment strategy](https://learn.microsoft.com/en-us/power-platform/guidance/adoption/environment-strategy)
- **8.1** **Environment group rule: FlowAutomationRestrictions**
  - **Rated:** Pass when at least one environment group rule set of this type exists, otherwise Info.
  - **Do:** No action; informational.
  - **Learn:** [Rules for environment groups](https://learn.microsoft.com/en-us/power-platform/admin/environment-groups-rules); [Environment groups](https://learn.microsoft.com/en-us/power-platform/admin/environment-groups)
- **8.2** **Flow trigger distribution (connector-based triggers only)**
  - **Rated:** Informational. The most common connector-based triggers. The inventory does not expose HTTP request triggers, so the definition scan below covers them.
  - **Do:** The inventory does not expose HTTP request triggers. The finding Flows started by an HTTP request trigger covers them when the Dataverse flow definition scan runs; otherwise review flows with "When an HTTP request is received" manually.
  - **Why:** A flow started by an HTTP request can be called by anyone who has the URL, so access and input need to be restricted.
  - **Learn:** [Add OAuth authentication for HTTP request triggers](https://learn.microsoft.com/en-us/power-automate/oauth-authentication); [Secure data used in cloud flows](https://learn.microsoft.com/en-us/power-automate/guidance/coding-guidelines/use-secure-inputs-outputs-triggers)
- **8.2** **Flows started by an HTTP request trigger**
  - **Rated:** Critical. Fail when an HTTP-triggered flow has Who can trigger the flow? set to Anyone (`triggerAuthenticationType` All, Anonymous or Anyone); Warning when none is set to Anyone but some flows do not state a recognized setting in their definition (verify those in the designer; the script does not assume what a missing setting means); Pass when every HTTP-triggered flow is restricted to Any user in my tenant or Specific users in my tenant, or when there are none. The evidence lists each flow with its setting and whether it is On, Off or Suspended. Needs the Dataverse flow definition scan.
  - **Do:** Set Who can trigger the flow? to Any user in my tenant or Specific users in my tenant on each flow, validate the input and treat the URL as a secret; review flows set to Anyone first.
  - **Why:** A flow started by an HTTP request can be called by anyone who has the URL, so access and input need to be restricted.
  - **Learn:** [Add OAuth authentication for HTTP request triggers](https://learn.microsoft.com/en-us/power-automate/oauth-authentication); [Secure data used in cloud flows](https://learn.microsoft.com/en-us/power-automate/guidance/coding-guidelines/use-secure-inputs-outputs-triggers)
- **8.3** **Possible hard-coded secrets in flow definitions (heuristic)**
  - **Rated:** Critical, heuristic. Fail when a flow definition contains a key, token, password or similar literal (values are never recorded); otherwise Pass. Needs the Dataverse flow definition scan.
  - **Do:** Move secrets to Key Vault-backed environment variables or managed identity and rotate exposed values.
  - **Why:** Secrets stored in flow definitions can be read by anyone with access to the flow and are hard to rotate.
  - **Learn:** [Environment variables for Azure Key Vault secrets](https://learn.microsoft.com/en-us/power-apps/maker/data-platform/environmentvariables-azure-key-vault-secrets); [Recommendations for protecting application secrets](https://learn.microsoft.com/en-us/power-platform/well-architected/security/application-secrets); [Secure data used in cloud flows](https://learn.microsoft.com/en-us/power-automate/guidance/coding-guidelines/use-secure-inputs-outputs-triggers)
- **8.4** **Flow run resubmission by other users restricted**
  - **Rated:** Medium. Pass when `powerPlatform.powerAutomate.disableFlowRunResubmission` is true, which Microsoft documents as the default (a setting the tenant does not return is read as the default); otherwise Info (recommended, never a gap): each customer decides whether people may resubmit other users' runs of flows that start with an instant trigger. Users can always resubmit their own runs.
  - **Do (optional):** keep flow run resubmission blocked unless people need to resubmit other users' runs, because a resubmission can use data from the original run (PPAC > Settings > Tenant settings > Power Automate flow run resubmission). Each customer decides.
  - **Why:** Resubmitting a run restarts it with the data of the original run, so letting other people resubmit runs lets them reach data they might not otherwise see.
  - **Learn:** [Cancel or resubmit flow runs in bulk](https://learn.microsoft.com/en-us/power-automate/how-tos-bulk-resubmit); [Tenant settings](https://learn.microsoft.com/en-us/power-platform/admin/tenant-settings)
- **8.5** **Secret-reading flow actions without secure outputs (heuristic)**
  - **Rated:** High, heuristic. Warning when a flow definition has an Azure Key Vault Get secret action or a Dataverse unbound action RetrieveEnvironmentVariableSecretValue (how Microsoft documents reading a Key Vault secret from an environment variable) whose Secure outputs setting is off (`runtimeConfiguration.secureData.properties` does not list `outputs`); otherwise Pass. Not verified instead of Pass when a definition that names such an action cannot be parsed. Secret values are never read or recorded; the evidence lists the flow, environment, action, kind and whether Secure outputs is on, and only actions written into the definition are found. Needs the Dataverse flow definition scan.
  - **Do:** Turn on Secure outputs (and Secure inputs on the action that uses the secret) for every action that returns a secret: open the action, select Settings, and turn on the toggles under Security.
  - **Why:** A secret that an action returns is written to the run history and the audit logs unless secure outputs is on, so everyone who can open the run could read it.
  - **Learn:** [Secure data used in cloud flows](https://learn.microsoft.com/en-us/power-automate/guidance/coding-guidelines/use-secure-inputs-outputs-triggers); [Environment variables for Azure Key Vault secrets](https://learn.microsoft.com/en-us/power-apps/maker/data-platform/environmentvariables-azure-key-vault-secrets); [Manage sensitive input like passwords](https://learn.microsoft.com/en-us/power-automate/how-tos-use-sensitive-input)
- **8.6** **Apps and flows using external-service connectors**
  - **Rated:** Warning when apps or flows use connectors such as SMTP, SFTP, FTP, Gmail, Dropbox, Google Drive, Box, Twitter/X, Facebook, Instagram, LinkedIn, consumer OneDrive or Outlook.com, Google Calendar or Contacts, Azure Blob Storage or HTTP with Entra ID; otherwise Pass.
  - **Do:** Review the data leaving the tenant through these connectors and confirm they are allowed by data policy.
  - **Why:** Flows and apps that send data to external services can move business data outside approved boundaries.
  - **Learn:** [Implement a data policy strategy](https://learn.microsoft.com/en-us/power-platform/guidance/adoption/dlp-strategy); [Connector endpoint filtering](https://learn.microsoft.com/en-us/power-platform/admin/connector-endpoint-filtering); [Connector classification](https://learn.microsoft.com/en-us/power-platform/admin/dlp-connector-classification)
- **8.6** **Flows calling external (non-Microsoft) hosts**
  - **Rated:** High, heuristic. Warning when a flow definition calls a URI on a non-Microsoft host; otherwise Pass. Needs the Dataverse flow definition scan.
  - **Do:** Confirm each destination is approved and covered by connector endpoint filtering.
  - **Why:** Flows and apps that send data to external services can move business data outside approved boundaries.
  - **Learn:** [Implement a data policy strategy](https://learn.microsoft.com/en-us/power-platform/guidance/adoption/dlp-strategy); [Connector endpoint filtering](https://learn.microsoft.com/en-us/power-platform/admin/connector-endpoint-filtering); [Connector classification](https://learn.microsoft.com/en-us/power-platform/admin/dlp-connector-classification)
- **8.6** **Flows calling endpoints over unencrypted HTTP (heuristic)**
  - **Rated:** Medium, heuristic. Warning when a flow definition has a static `http://` address (localhost is ignored); otherwise Pass. Only addresses written into the definition are found, so an address built at run time or read from a variable is not seen. Only the host is recorded, never the full address or its query string. Needs the Dataverse flow definition scan.
  - **Do:** Use an https:// address for each destination so the request and its data are encrypted in transit, or ask the owner of the endpoint to offer HTTPS.
  - **Why:** A request sent over http:// is not encrypted in transit, so anyone on the network path can read or change the data and any credentials in it.
  - **Learn:** [Recommendations for data encryption](https://learn.microsoft.com/en-us/power-platform/well-architected/security/encryption); [Connector endpoint filtering](https://learn.microsoft.com/en-us/power-platform/admin/connector-endpoint-filtering); [Data policies](https://learn.microsoft.com/en-us/power-platform/admin/wp-data-loss-prevention)
- **8.6** **Dataverse service endpoints and webhooks**
  - **Rated:** High, heuristic. Warning when a service endpoint or webhook registered in Dataverse has a destination that is not confirmed as hosted by Microsoft or Azure (the host is compared with Microsoft and Azure domains, so a customer-owned app on Azure still counts as Azure-hosted); Info when every destination is; Pass when none are registered. Endpoints the platform creates for its own features, such as Managed Data Lake, have no address; they are listed as Microsoft platform and are not counted. Hosting on Azure is not approval. Only the destination host is shown: the address, its query string and any key in it are never recorded.
  - **Do:** Confirm each destination outside Microsoft and Azure is approved and covered by your data policies, prefer an authentication type that keeps the key out of the address, and remove endpoints that are no longer used.
  - **Why:** A service endpoint or webhook sends Dataverse record data to another system whenever something changes, so each destination should be known and approved.
  - **Learn:** [Use Webhooks to Create External Handlers for Server Events](https://learn.microsoft.com/en-us/power-apps/developer/data-platform/use-webhooks); [Register a WebHook](https://learn.microsoft.com/en-us/power-apps/developer/data-platform/register-web-hook); [Recommendations for protecting application secrets](https://learn.microsoft.com/en-us/power-platform/well-architected/security/application-secrets)
- **8.8** **Suspended flows**
  - **Rated:** Medium. Warning when any cloud flow is suspended; otherwise Pass. Needs the Dataverse flow definition scan.
  - **Do:** Fix or retire suspended flows; Power Automate suspends flows after repeated failures.
  - **Why:** A suspended flow usually means repeated failures, so the process it automates is silently not running.
  - **Learn:** [Limits of automated, scheduled, and instant flows](https://learn.microsoft.com/en-us/power-automate/limits-and-config); [Actions overview (Advisor recommendations)](https://learn.microsoft.com/en-us/power-platform/admin/power-platform-advisor)

## Copilot Studio

### 9. Copilot Studio: configuration and publishing

*Why this area matters:* An agent is an externally reachable application. How it authenticates users, where it is published and who can edit it determines its exposure.

- **9.1** **Agents configured with No authentication**
  - **Rated:** Critical. Fail when a published agent has no authentication; Warning when only unpublished agents do; Pass when none. Also covers 5.2 and 9.5.
  - **Do:** Switch to Authenticate with Microsoft or manual Entra ID, and block the unauthenticated chat connector in a data policy.
  - **Why:** Agents without authentication answer anyone, so they must not be able to reach internal knowledge or actions.
  - **Learn:** [Configure user authentication](https://learn.microsoft.com/en-us/microsoft-copilot-studio/configuration-end-user-authentication); [Copilot Studio security and governance](https://learn.microsoft.com/en-us/microsoft-copilot-studio/security-and-governance)
- **9.1** **Authentication mode distribution**
  - **Rated:** Informational. Count of agents per authentication mode.
  - **Do:** No action; informational.
  - **Learn:** [Configure user authentication](https://learn.microsoft.com/en-us/microsoft-copilot-studio/configuration-end-user-authentication); [Copilot Studio security and governance](https://learn.microsoft.com/en-us/microsoft-copilot-studio/security-and-governance)
- **9.1** **Agents reachable from other Microsoft Entra tenants (multitenant access)**
  - **Rated:** High. Warning when an agent uses the access control policy Any (multi-tenant), which matches Copilot Studio multitenant mode (preview); otherwise Pass. The value also shows how many agents use each access policy.
  - **Do:** Confirm each of these agents is meant to be used from other Microsoft Entra tenants and turn multitenant mode off where it is not. Turning on tenant isolation (PPAC > Security > Identity and access) also blocks multitenant use.
  - **Why:** An agent open to other Microsoft Entra tenants can be used by people outside your organization, so each one should be a deliberate choice.
  - **Learn:** [Multitenant mode in Copilot Studio (preview)](https://learn.microsoft.com/en-us/microsoft-copilot-studio/multi-tenant-overview); [Restrict cross-tenant inbound and outbound access](https://learn.microsoft.com/en-us/power-platform/admin/cross-tenant-restrictions); [Configure user authentication](https://learn.microsoft.com/en-us/microsoft-copilot-studio/configuration-end-user-authentication)
- **9.1** **Agents that do not ask users to sign in up front**
  - **Rated:** High. For published agents with manual authentication: Warning when sign-in is only requested when a topic needs it and the agent also uses maker credentials or SharePoint knowledge; Info when sign-in is optional but no such capability is present; Pass when sign-in is always required.
  - **Do:** Turn on Require users to sign in for agents that reach sensitive or restricted information (Copilot Studio > Settings > Security > Authentication). Leave it off only for agents that are meant to be public.
  - **Why:** When sign-in waits until a topic asks for it, anyone can start a conversation, so agents that reach sensitive data should require sign-in first.
  - **Learn:** [Configure user authentication](https://learn.microsoft.com/en-us/microsoft-copilot-studio/configuration-end-user-authentication); [Copilot Studio security and governance](https://learn.microsoft.com/en-us/microsoft-copilot-studio/security-and-governance)
- **9.2** **Agents published to external or open-web channels**
  - **Rated:** Critical. Warning when an agent is published to the Demo website, a custom website, Direct Line, WhatsApp, Facebook, telephony, Twilio, Slack, Telegram, Line or GroupMe; otherwise Pass.
  - **Do:** Confirm each web/external agent requires authentication, uses secured web channel access and is intentionally public.
  - **Why:** Open and website channels expose agents to the internet, where an unauthenticated agent can leak data or be abused.
  - **Learn:** [Publish and deploy your agent: key concepts](https://learn.microsoft.com/en-us/microsoft-copilot-studio/publication-fundamentals-publish-channels); [Configure web and Direct Line channel security](https://learn.microsoft.com/en-us/microsoft-copilot-studio/configure-web-security); [Configure user authentication](https://learn.microsoft.com/en-us/microsoft-copilot-studio/configuration-end-user-authentication)
- **9.3** **Unauthenticated agents on open channels**
  - **Rated:** Critical. Fail for any agent with no authentication on the Demo website, a custom website, Direct Line, WhatsApp or Facebook. Only shown when such an agent exists.
  - **Do:** Highest priority: require authentication or unpublish these agents.
  - **Why:** Open and website channels expose agents to the internet, where an unauthenticated agent can leak data or be abused.
  - **Learn:** [Publish and deploy your agent: key concepts](https://learn.microsoft.com/en-us/microsoft-copilot-studio/publication-fundamentals-publish-channels); [Configure web and Direct Line channel security](https://learn.microsoft.com/en-us/microsoft-copilot-studio/configure-web-security); [Configure user authentication](https://learn.microsoft.com/en-us/microsoft-copilot-studio/configuration-end-user-authentication)
- **9.4** **Agent sharing scope**
  - **Rated:** Fail when an agent is shared with the entire tenant; Warning when an agent has more than 5 editors or more than 100 individual viewers; otherwise Pass. The editors and viewers are counted, not named.
  - **Do:** Share by security group, reduce co-authors, and require review for tenant-wide sharing (Sharing and CopilotAuth rules in environment groups).
  - **Why:** Sharing an agent tenant-wide puts it in front of every user, guests included.
  - **Learn:** [Share agents with other users](https://learn.microsoft.com/en-us/microsoft-copilot-studio/admin-share-bots); [Copilot Studio security and governance](https://learn.microsoft.com/en-us/microsoft-copilot-studio/security-and-governance)
- **9.4** **Agent sharing limits on the default environment**
  - **Rated:** Medium. Pass when the default environment is managed (and not in a group) and limits agent sharing (no security groups, a viewer cap, or no editor sharing); otherwise Info. Only reported when the default environment is managed and assessed. Optional and a customer decision.
  - **Do (optional):** set agent sharing limits in the default environment: restrict sharing with security groups, cap the number of viewers and decide whether owners may add editors (PPAC > Environments > Edit Managed Environments > Limit sharing > Agent sharing rules).
  - **Why:** Sharing limits control how widely an agent spreads and whether owners can add editors without an admin.
  - **Learn:** [Limit sharing in Managed Environments](https://learn.microsoft.com/en-us/power-platform/admin/managed-environment-sharing-limits); [Share agents with other users](https://learn.microsoft.com/en-us/microsoft-copilot-studio/admin-share-bots); [Secure the default environment](https://learn.microsoft.com/en-us/power-platform/guidance/adoption/secure-default-environment)
- **9.6** **Environment group rule: GenerativeAISettings**
  - **Rated:** Warning when no environment group rule set of this type exists; otherwise Pass.
  - **Do:** Configure the GenerativeAISettings rule on environment groups; it controls generative AI features in Copilot Studio.
  - **Why:** Environment group rules for Copilot settings enforce one standard for agent behavior.
  - **Learn:** [Rules for environment groups](https://learn.microsoft.com/en-us/power-platform/admin/environment-groups-rules); [Copilot Studio security and governance](https://learn.microsoft.com/en-us/microsoft-copilot-studio/security-and-governance)
- **9.6** **Environment group rule: Copilot**
  - **Rated:** Pass when at least one environment group rule set of this type exists, otherwise Info.
  - **Do:** No action; informational.
  - **Learn:** [Rules for environment groups](https://learn.microsoft.com/en-us/power-platform/admin/environment-groups-rules); [Copilot Studio security and governance](https://learn.microsoft.com/en-us/microsoft-copilot-studio/security-and-governance)
- **9.6** **Microsoft 365 Copilot web search policy**
  - **Rated:** Informational. Reads the Cloud Policy setting `microsoft.copilot.allowwebsearch` (`GET /beta/copilot/admin/policySettings/{id}`, delegated `CopilotPolicySettings.Read`): 0 web search enabled in Microsoft 365 Copilot and Copilot Chat, 1 disabled in both, 2 disabled in Copilot Work mode (including Researcher and Cowork) and enabled in Web mode and Copilot Chat. Info with the configured value, or "Not configured" with a "Recommended" action. Without a value, web search is available to users unless the policy "Allow the use of additional optional connected experiences in Office" is Disabled or a group-level policy turns it off; in US government clouds it stays off until this policy turns it on. A setting that only a group-level Cloud Policy configures, or a read that fails or returns an unexpected shape, is Not verified, never "not configured".
  - **Do (optional):** decide on purpose whether Copilot may use public web content, and set the "Allow web search in Copilot" Cloud Policy in the Microsoft 365 Apps admin center (Enabled, Disabled, or Disabled in Copilot Work mode only). Shown only when the policy is not configured.
  - **Why:** Web search lets Copilot use public web content, which Microsoft Learn says is handled under different terms than your Microsoft 365 data, so decide on purpose whether it is allowed.
  - **Learn:** [Data, privacy, and security for web search in Microsoft Copilot and Microsoft Copilot Chat](https://learn.microsoft.com/en-us/copilot/plan/manage-public-web-access); [Configure Microsoft Copilot settings in the Microsoft 365 admin center](https://learn.microsoft.com/en-us/copilot/implement/configure-copilot-admin-center); [Get copilotPolicySetting](https://learn.microsoft.com/en-us/microsoft-365/copilot/extensibility/api/admin-settings/copilotpolicysetting-get)
- **9.6** **AI feature settings in environments (Power Apps, Dynamics 365 Customer Service, Power Pages)**
  - **Rated:** Informational. Reads the Copilot and AI feature settings of the environment management settings call (`GET environmentmanagement/environments/{id}/settings`, a preview operation of the Power Platform API, the same call as findings 14.1, 11.2, 11.8, 7.5 and 7.9): `powerApps_ChartVisualization`, `powerApps_CopilotChat`, `powerApps_EnableFormInsights`, `powerApps_FormPredictAutomatic`, `powerApps_FormPredictSmartPaste`, `powerApps_NLSearch`, `d365CustomerService_AIAgents`, `d365CustomerService_Copilot` and nine `powerPages_Allow...Copilot...` settings. Booleans show as On or Off; the Power Pages values are strings that Microsoft Learn does not list, so they show as returned. Settings the service does not return for an environment are not listed, and when none is returned for any environment the run records a limitation. Info with one evidence row per environment and setting, and a "Recommended" action. There is no pass or fail because each customer decides which AI features to turn on.
  - **Do (optional):** confirm that each AI feature is on or off on purpose for the data in that environment, and manage them by environment or environment group in the Copilot hub settings of the Power Platform admin center.
  - **Why:** Copilot and AI assistance features can read and summarize the data in an environment, so each one should be on or off on purpose for the data it holds.
  - **Learn:** [Track, manage, and scale Copilot adoption in the Power Platform](https://learn.microsoft.com/en-us/power-platform/admin/copilot/copilot-hub); [Copilot hub for Power Pages](https://learn.microsoft.com/en-us/power-pages/admin/copilot-hub); [Manage Copilot features in Customer Service](https://learn.microsoft.com/en-us/dynamics365/customer-service/administer/configure-copilot-features)
- **9.7** **Agents making HTTP requests from topics**
  - **Rated:** High. Fail when an HTTP request node uses a URL built at run time (so it cannot be reviewed); Warning when HTTP request nodes exist with fixed URLs; Pass when none. Needs the Dataverse agent scan.
  - **Do:** Allow-list endpoints with connector endpoint filtering or block the HTTP connector; avoid URLs built from user input.
  - **Why:** HTTP requests from topics send data to external endpoints that data policies may not govern.
  - **Learn:** [Configure data policies for agents](https://learn.microsoft.com/en-us/microsoft-copilot-studio/admin-data-loss-prevention); [Connector endpoint filtering](https://learn.microsoft.com/en-us/power-platform/admin/connector-endpoint-filtering); [Copilot Studio security and governance](https://learn.microsoft.com/en-us/microsoft-copilot-studio/security-and-governance)
- **9.7** **Possible hard-coded secrets in agent topics (heuristic)**
  - **Rated:** Critical, heuristic. Fail when a topic contains a key, token, password or similar literal (values are never recorded); otherwise Pass. Needs the Dataverse agent scan.
  - **Do:** Move secrets to Azure Key Vault-backed environment variables or managed identity and rotate the exposed values.
  - **Why:** Secrets written into agent topics can be read by anyone who can edit or export the agent and are hard to rotate.
  - **Learn:** [Environment variables for Azure Key Vault secrets](https://learn.microsoft.com/en-us/power-apps/maker/data-platform/environmentvariables-azure-key-vault-secrets); [Recommendations for protecting application secrets](https://learn.microsoft.com/en-us/power-platform/well-architected/security/application-secrets); [Copilot Studio security and governance](https://learn.microsoft.com/en-us/microsoft-copilot-studio/security-and-governance)
- **9.8** **Who holds the agent author roles**
  - **Rated:** Informational. For each scanned environment, how many enabled, interactive users hold System Administrator, System Customizer, Environment Maker, Bot Author (deprecated) or Bot Contributor directly (a user with several roles is counted in each, and counts stop at 5,000), and how many teams hold each role with how many team memberships. Custom roles with the same privileges are not evaluated (Microsoft publishes no list of the privileges that make a role administer or build, so a rule would be a guess), and role names are matched in English. Not verified when none of this can be read.
  - **Do (optional):** keep System Administrator and System Customizer to a few named people, give makers Environment Maker in development environments only, and assign roles through group teams. Shown when an environment has more than 5 users with System Administrator or System Customizer.
  - **Why:** The roles that let people build and change agents decide who can alter what an agent says and does, so they should reach as few people as the work needs.
  - **Learn:** [Secure your Copilot Studio projects](https://learn.microsoft.com/en-us/microsoft-copilot-studio/guidance/sec-gov-phase3); [Security roles and privileges for Dataverse](https://learn.microsoft.com/en-us/power-platform/admin/security-roles-privileges); [Manage group teams](https://learn.microsoft.com/en-us/power-platform/admin/manage-group-teams)
- **9.9** **Agent lifecycle: drafts, stale publishes, quarantine**
  - **Rated:** Warning when an agent was never published and is older than 90 days, or was last published more than 365 days ago (`-StaleDays`); otherwise Pass. Quarantined agents are listed too.
  - **Do:** Delete or archive abandoned agents and review stale published agents with their owners.
  - **Why:** Drafts, stale publishes and orphaned agents are unmanaged risk, so retire or reassign them.
  - **Learn:** [Quarantine agents with the Power Platform API](https://learn.microsoft.com/en-us/microsoft-copilot-studio/admin-api-quarantine); [Create and manage custom solutions](https://learn.microsoft.com/en-us/microsoft-copilot-studio/authoring-solutions-overview); [Copilot Studio security and governance](https://learn.microsoft.com/en-us/microsoft-copilot-studio/security-and-governance)

### 10. Copilot Studio: knowledge

*Why this area matters:* Agents surface whatever their knowledge sources let them reach. Oversharing in SharePoint and other sources becomes immediately discoverable once an agent can search it.

- **10.1** **Knowledge sources referenced by agents**
  - **Rated:** Informational. Agents that reference SharePoint sites or public websites. Needs the Dataverse agent scan.
  - **Do:** Review permissions and sensitivity labels on each referenced SharePoint site before agents can search it.
  - **Why:** Knowledge sources decide what an agent can reveal, so each one should be approved and access-controlled.
  - **Learn:** [Knowledge sources summary](https://learn.microsoft.com/en-us/microsoft-copilot-studio/knowledge-copilot-studio); [Copilot Studio security and governance](https://learn.microsoft.com/en-us/microsoft-copilot-studio/security-and-governance)
- **10.4** **Agents grounded on SharePoint without user authentication**
  - **Rated:** Critical. Fail when an agent with SharePoint knowledge does not require sign-in; otherwise Pass. Needs the Dataverse agent scan.
  - **Do:** Require authentication on these agents, or remove the SharePoint knowledge source until sign-in is enforced.
  - **Why:** SharePoint knowledge without user authentication can expose internal content to anonymous users.
  - **Learn:** [Add SharePoint as a knowledge source](https://learn.microsoft.com/en-us/microsoft-copilot-studio/knowledge-add-sharepoint); [Configure user authentication](https://learn.microsoft.com/en-us/microsoft-copilot-studio/configuration-end-user-authentication); [Knowledge sources summary](https://learn.microsoft.com/en-us/microsoft-copilot-studio/knowledge-copilot-studio)
- **10.5** **Agents with web search enabled as a knowledge source**
  - **Rated:** Warning when any agent has web search enabled; otherwise Pass.
  - **Do:** Limit public-web grounding to approved sites with endpoint filtering and disable it where agents handle internal data.
  - **Why:** Public websites and web search let agents answer from content nobody on your side has vetted.
  - **Learn:** [Add a public website as a knowledge source](https://learn.microsoft.com/en-us/microsoft-copilot-studio/knowledge-add-public-website); [Knowledge sources summary](https://learn.microsoft.com/en-us/microsoft-copilot-studio/knowledge-copilot-studio)
- **10.5** **Agents grounded on public websites**
  - **Rated:** High. Warning when an agent references public websites or the classic public data source; otherwise Pass. Needs the Dataverse agent scan.
  - **Do:** Limit public grounding to approved domains with endpoint filtering and confirm answers are acceptable for the audience.
  - **Why:** Public websites and web search let agents answer from content nobody on your side has vetted.
  - **Learn:** [Add a public website as a knowledge source](https://learn.microsoft.com/en-us/microsoft-copilot-studio/knowledge-add-public-website); [Knowledge sources summary](https://learn.microsoft.com/en-us/microsoft-copilot-studio/knowledge-copilot-studio)
- **10.8** **Agents allowed to answer from general model knowledge**
  - **Rated:** Info when any agent allows general AI knowledge; otherwise Pass. Needs the Dataverse agent scan.
  - **Do:** For regulated or policy-bound scenarios, restrict answers to approved knowledge and require citations.
  - **Why:** Allowing general model knowledge can produce answers that are not grounded in your approved content.
  - **Learn:** [FAQ for generative answers](https://learn.microsoft.com/en-us/microsoft-copilot-studio/faqs-generative-answers); [Knowledge sources summary](https://learn.microsoft.com/en-us/microsoft-copilot-studio/knowledge-copilot-studio)

### 11. Copilot Studio: tools, MCP and autonomy

*Why this area matters:* Tools let an agent take actions. Combined with autonomy and untrusted input, they turn a chat risk into an action risk, so credential mode, scope and approval matter most.

- **11.1** **Tool inventory (top agents by operations)**
  - **Rated:** Informational. The 25 agents with the most tool and knowledge operations.
  - **Do:** No action; informational.
  - **Learn:** [Add tools to custom agents](https://learn.microsoft.com/en-us/microsoft-copilot-studio/add-tools-custom-agent); [Configure data policies for agents](https://learn.microsoft.com/en-us/microsoft-copilot-studio/admin-data-loss-prevention); [Copilot Studio security and governance](https://learn.microsoft.com/en-us/microsoft-copilot-studio/security-and-governance)
- **11.2** **Agent tools using maker-provided credentials**
  - **Rated:** Critical. Warning when a tool operation (other than knowledge) uses the maker's connection; otherwise Pass. Also covers 5.3 and 9.5.
  - **Do:** Move tools to end-user credentials (PPAC > environment/group > Control maker credential options) or document each exception. Note: enforcing end-user credentials breaks scheduled/autonomous agents.
  - **Why:** A tool that runs as the maker gives every user of the agent the maker's access, which breaks least privilege.
  - **Learn:** [Add tools to custom agents](https://learn.microsoft.com/en-us/microsoft-copilot-studio/add-tools-custom-agent); [Configure data policies for agents](https://learn.microsoft.com/en-us/microsoft-copilot-studio/admin-data-loss-prevention); [Copilot Studio security and governance](https://learn.microsoft.com/en-us/microsoft-copilot-studio/security-and-governance)
- **11.2** **Computer use: stored credentials or shared machines allowed**
  - **Rated:** High. Warning when an environment allows computer-use credentials or shared machines; otherwise Pass. Also covers 5.10.
  - **Do:** Disable computer-use credential and shared-machine settings unless a reviewed scenario needs them.
  - **Why:** Computer use with stored credentials or shared machines can act with broad rights on desktops.
  - **Learn:** [Computer use in Copilot Studio](https://learn.microsoft.com/en-us/microsoft-copilot-studio/computer-use); [Add tools to custom agents](https://learn.microsoft.com/en-us/microsoft-copilot-studio/add-tools-custom-agent)
- **11.3** **Write-like tool operations running as the maker**
  - **Rated:** Critical, heuristic. Fail when an operation whose name looks like a write (Post, Send, Create, Update, Delete, Add, Remove, Run, Approve and similar) uses maker credentials; otherwise Pass.
  - **Do:** Require end-user credentials or user confirmation for these actions; confirm the maker account is least privilege.
  - **Why:** Write-like actions that run as the maker or without user consent can change data without the user approving it.
  - **Learn:** [Add tools to custom agents](https://learn.microsoft.com/en-us/microsoft-copilot-studio/add-tools-custom-agent); [Configure data policies for agents](https://learn.microsoft.com/en-us/microsoft-copilot-studio/admin-data-loss-prevention); [Copilot Studio security and governance](https://learn.microsoft.com/en-us/microsoft-copilot-studio/security-and-governance)
- **11.3** **Write-like tools available "Anytime" without end-user consent**
  - **Rated:** Heuristic. Warning when a write-like operation can run Anytime without end-user consent; otherwise Pass.
  - **Do:** Set whenCanBeUsed to specific topics or add confirmation for impactful actions.
  - **Why:** Write-like actions that run as the maker or without user consent can change data without the user approving it.
  - **Learn:** [Add tools to custom agents](https://learn.microsoft.com/en-us/microsoft-copilot-studio/add-tools-custom-agent); [Configure data policies for agents](https://learn.microsoft.com/en-us/microsoft-copilot-studio/admin-data-loss-prevention); [Copilot Studio security and governance](https://learn.microsoft.com/en-us/microsoft-copilot-studio/security-and-governance)
- **11.4** **Autonomous agents (external triggers)**
  - **Rated:** Critical. Fail when an agent that runs on an event trigger also uses maker-credential tools; Warning when any autonomous agent exists; Pass when none. Needs the Dataverse agent scan.
  - **Do:** Give autonomous agents a reviewed service identity, least-privilege tools, volume limits and monitoring; avoid maker credentials with broad access.
  - **Why:** Autonomous agents act without a person present, so they need a reviewed identity, limits and monitoring.
  - **Learn:** [Event trigger overview](https://learn.microsoft.com/en-us/microsoft-copilot-studio/authoring-triggers-about); [Add tools to custom agents](https://learn.microsoft.com/en-us/microsoft-copilot-studio/add-tools-custom-agent); [Copilot Studio security and governance](https://learn.microsoft.com/en-us/microsoft-copilot-studio/security-and-governance)
- **11.5** **Agents invoking MCP or external agent actions**
  - **Rated:** Warning when an agent has MCP or external-agent task actions; otherwise Pass. Needs the Dataverse agent scan.
  - **Do:** Confirm each MCP server is approved, owned and authenticated; blocking Power Platform connectors by data policy also blocks MCP tools.
  - **Why:** MCP servers and external agents extend an agent's reach into systems you may not control.
  - **Learn:** [Connect an agent to an MCP server](https://learn.microsoft.com/en-us/microsoft-copilot-studio/mcp-add-existing-server-to-agent); [Add other agents overview](https://learn.microsoft.com/en-us/microsoft-copilot-studio/authoring-add-other-agents); [Add tools to custom agents](https://learn.microsoft.com/en-us/microsoft-copilot-studio/add-tools-custom-agent)
- **11.7** **Agents calling endpoints over unencrypted HTTP (heuristic)**
  - **Rated:** Medium, heuristic. Warning when an agent topic has an HTTP request node with a static `http://` address (localhost and addresses built with a formula are ignored); otherwise Pass. Only the host is recorded, never the full address or its query string. Needs the Dataverse agent scan.
  - **Do:** Use an https:// address for each HTTP request node so the request and its data are encrypted in transit, or ask the owner of the endpoint to offer HTTPS.
  - **Why:** A request sent over http:// is not encrypted in transit, so anyone on the network path can read or change the data and any credentials in it.
  - **Learn:** [Recommendations for data encryption](https://learn.microsoft.com/en-us/power-platform/well-architected/security/encryption); [Configure data policies for agents](https://learn.microsoft.com/en-us/microsoft-copilot-studio/admin-data-loss-prevention); [Connector endpoint filtering](https://learn.microsoft.com/en-us/power-platform/admin/connector-endpoint-filtering)
- **11.8** **Connected agents and code interpreter settings**
  - **Rated:** Informational. Environments that allow agent-to-agent calls or the code interpreter.
  - **Do:** Enable agent-to-agent calls and code execution only in environments where the permission boundaries have been reviewed.
  - **Why:** Connected agents and skills pass data between agents, so each hop needs to be trusted.
  - **Learn:** [Add other agents overview](https://learn.microsoft.com/en-us/microsoft-copilot-studio/authoring-add-other-agents); [Add tools to custom agents](https://learn.microsoft.com/en-us/microsoft-copilot-studio/add-tools-custom-agent); [Copilot Studio security and governance](https://learn.microsoft.com/en-us/microsoft-copilot-studio/security-and-governance)
- **11.8** **Agents invoking Azure Bot Service skills**
  - **Rated:** Warning when an agent invokes a skill; otherwise Pass. Needs the Dataverse agent scan.
  - **Do:** Allow-list skills or block the Skills with Copilot Studio connector.
  - **Why:** Connected agents and skills pass data between agents, so each hop needs to be trusted.
  - **Learn:** [Add other agents overview](https://learn.microsoft.com/en-us/microsoft-copilot-studio/authoring-add-other-agents); [Add tools to custom agents](https://learn.microsoft.com/en-us/microsoft-copilot-studio/add-tools-custom-agent); [Copilot Studio security and governance](https://learn.microsoft.com/en-us/microsoft-copilot-studio/security-and-governance)

### 12. Responsible AI and quality

*Why this area matters:* Security controls prevent unauthorized access; responsible-AI controls prevent harmful, wrong or manipulated answers. Both are needed before agents influence decisions.

- **12.1** **Agents with reduced content moderation**
  - **Rated:** Warning when an agent uses a low or minimal moderation level (unset means the platform default); otherwise Pass. Needs the Dataverse agent scan.
  - **Do:** Confirm a reduced moderation level is intended for the audience and use case, especially on agents with open channels.
  - **Why:** Weaker content moderation raises the chance of harmful or off-topic responses.
  - **Learn:** [FAQ for generative answers](https://learn.microsoft.com/en-us/microsoft-copilot-studio/faqs-generative-answers); [Copilot Studio security and governance](https://learn.microsoft.com/en-us/microsoft-copilot-studio/security-and-governance)

## Operate

### 13. ALM and DevOps

*Why this area matters:* Repeatable, reviewed deployment is both a quality and a security control. Manual production changes bypass review, break traceability and cause drift.

- **13.1** **Agents delivered in managed solutions (preview field)**
  - **Rated:** Warning when an agent reports that it is not in a managed solution; otherwise Pass. Uses a preview inventory field.
  - **Do:** Package production agents in solutions and deploy through pipelines.
  - **Why:** Managed solutions deployed through pipelines give repeatable, reviewable releases instead of untracked changes in production.
  - **Learn:** [Create and manage custom solutions](https://learn.microsoft.com/en-us/microsoft-copilot-studio/authoring-solutions-overview); [Solution concepts for ALM](https://learn.microsoft.com/en-us/power-platform/alm/solution-concepts-alm)
- **13.1** **Production environments use managed solutions only**
  - **Rated:** Warning when a production environment has unmanaged solutions or no managed solutions; otherwise Pass.
  - **Do:** Deploy managed solutions through pipelines; do not build directly in production.
  - **Why:** Managed solutions deployed through pipelines give repeatable, reviewable releases instead of untracked changes in production.
  - **Learn:** [Solution concepts for ALM](https://learn.microsoft.com/en-us/power-platform/alm/solution-concepts-alm); [Pipelines in Power Platform](https://learn.microsoft.com/en-us/power-platform/alm/pipelines); [Create and manage custom solutions](https://learn.microsoft.com/en-us/microsoft-copilot-studio/authoring-solutions-overview)
- **13.1** **Solutions that use the default publisher**
  - **Rated:** Informational. Info when a solution in a scanned environment uses the default publisher (recognized by its unique name, DefaultPublisher or CDSDefaultPublisher, or its fixed identifier); Pass when none does. The built-in Default, Active, Basic and System solutions are left out.
  - **Do (optional):** create a publisher with your own prefix and create solutions under it, so components can be traced and solutions move between environments cleanly.
  - **Why:** Solutions under the default publisher get a generic prefix, so their components cannot be traced to a team or product and are harder to move between environments.
  - **Learn:** [Create a solution in Power Apps](https://learn.microsoft.com/en-us/power-apps/maker/data-platform/create-solution); [Solution concepts for ALM](https://learn.microsoft.com/en-us/power-platform/alm/solution-concepts-alm)

### 14. Monitoring and response

*Why this area matters:* You can only defend what you can see. Audit trails, alerting and rehearsed response shorten detection and containment time for misuse or compromise.

- **14.1** **Copilot Studio conversation audit logging enabled**
  - **Rated:** Critical. Fail when conversation audit logging is off in a production, default or sandbox environment; Warning when it is off only elsewhere; otherwise Pass.
  - **Do:** Enable conversation audit logging (environment management settings) so agent conversations reach Purview audit.
  - **Why:** Conversation audit logging records what agents said and did, which investigations and compliance reviews depend on.
  - **Learn:** [View admin activity logs in Microsoft Purview](https://learn.microsoft.com/en-us/power-platform/admin/activity-logging-auditing/activity-logs-power-platform-admin); [Control transcript access and retention](https://learn.microsoft.com/en-us/microsoft-copilot-studio/admin-transcript-controls); [Monitor agent performance](https://learn.microsoft.com/en-us/microsoft-copilot-studio/analytics-overview)
- **14.3** **Weekly admin digest enabled**
  - **Rated:** Medium. Pass when `powerPlatform.governance.disableAdminDigest` is false, otherwise Info (recommended, never a gap): the digest is a Managed Environments feature.
  - **Do (optional):** keep the admin digest on so managed environment usage and recommendations reach admins.
  - **Why:** The weekly admin digest keeps new risks in front of admins without anyone having to go looking.
  - **Learn:** [Tenant settings](https://learn.microsoft.com/en-us/power-platform/admin/tenant-settings); [Rules for environment groups](https://learn.microsoft.com/en-us/power-platform/admin/environment-groups-rules)
- **14.3** **Environment group rule: AdminDigest**
  - **Rated:** Pass when at least one environment group rule set of this type exists, otherwise Info.
  - **Do:** No action; informational.
  - **Learn:** [Tenant settings](https://learn.microsoft.com/en-us/power-platform/admin/tenant-settings); [Rules for environment groups](https://learn.microsoft.com/en-us/power-platform/admin/environment-groups-rules)
- **14.8** **Governance KPIs (this run)**
  - **Rated:** Informational. The KPI tiles from the summary (environments, managed environment %, agents, unauthenticated agents, orphaned assets and more) to track monthly and compare with a baseline.
  - **Do:** Track these monthly: managed environment %, unauthenticated agents, orphaned assets, maker-credential agents, tenant-wide shared agents.
  - **Why:** Tracking these indicators over time shows whether governance is improving.
  - **Learn:** [Manage Power Platform adoption at scale](https://learn.microsoft.com/en-us/power-platform/guidance/adoption/govern-at-scale); [Power Platform governance overview and strategy](https://learn.microsoft.com/en-us/power-platform/guidance/adoption/admin-best-practices)

### 15. Capacity and cost

*Why this area matters:* Unmetered consumption becomes a security and operational risk: autonomous agents can exhaust credits, and license gaps push work into shadow tenants.

- **15.1** **Add-on capacity allocation limited to admins**
  - **Rated:** Low. Pass when `disableCapacityAllocationByEnvironmentAdmins` is true, so only specific admins (Power Platform administrators and Dynamics 365 administrators) can allocate add-on capacity to an environment; otherwise Info (recommended, never a gap). A setting the tenant does not return is read as the documented default (false). Dataverse storage add-ons are not allocated to environments, so this setting does not affect them.
  - **Do (optional):** restrict who can allocate add-on capacity to Only specific admins, so purchased capacity such as AI Builder credits, app passes and portal page views is assigned on purpose (PPAC > Settings > Tenant settings > Add-on capacity assignments). Each customer decides.
  - **Why:** Add-on capacity is bought once and then assigned to environments, so deciding who can assign it keeps paid capacity from being spread across environments with nobody owning the choice.
  - **Learn:** [Capacity add-ons](https://learn.microsoft.com/en-us/power-platform/admin/capacity-add-on); [Tenant settings](https://learn.microsoft.com/en-us/power-platform/admin/tenant-settings)
- **15.2** **Pay-as-you-go billing policies**
  - **Rated:** Informational. Billing policies with status and linked subscription. Caps are not readable through the API.
  - **Do:** Confirm budgets, caps and alerts exist for each linked Azure subscription (Azure Cost Management) and for Copilot Studio credits; caps are not readable through this API.
  - **Why:** Credit boundaries stop one agent or environment from draining the shared pool or causing unexpected cost.
  - **Learn:** [Manage Copilot Credits and capacity](https://learn.microsoft.com/en-us/power-platform/admin/manage-copilot-studio-copilot-credits-capacity); [Govern Copilot Credit consumption](https://learn.microsoft.com/en-us/microsoft-copilot-studio/guidance/govern-credit-consumption); [Billing rates and management](https://learn.microsoft.com/en-us/microsoft-copilot-studio/requirements-messages-management)
- **15.2** **Copilot credit boundaries by environment**
  - **Rated:** High. Warning when an environment is in overage, or when a developer, trial, sandbox or default environment draws on the tenant credit pool with no allocation; otherwise Pass.
  - **Do:** Allocate defined credits to exploration and test environments and turn off tenant-pool draw; use agent-level limits where a hard stop is needed.
  - **Why:** Credit boundaries stop one agent or environment from draining the shared pool or causing unexpected cost.
  - **Learn:** [Manage Copilot Credits and capacity](https://learn.microsoft.com/en-us/power-platform/admin/manage-copilot-studio-copilot-credits-capacity); [Govern Copilot Credit consumption](https://learn.microsoft.com/en-us/microsoft-copilot-studio/guidance/govern-credit-consumption); [Billing rates and management](https://learn.microsoft.com/en-us/microsoft-copilot-studio/requirements-messages-management)
- **15.2** **Exploration and test environments consuming credits**
  - **Rated:** Info when developer, trial or sandbox environments have consumed credits; otherwise Pass.
  - **Do:** No action; informational.
  - **Learn:** [Manage Copilot Credits and capacity](https://learn.microsoft.com/en-us/power-platform/admin/manage-copilot-studio-copilot-credits-capacity); [Govern Copilot Credit consumption](https://learn.microsoft.com/en-us/microsoft-copilot-studio/guidance/govern-credit-consumption); [Billing rates and management](https://learn.microsoft.com/en-us/microsoft-copilot-studio/requirements-messages-management)
- **15.2** **Copilot Credits spending policies (Microsoft 365)**
  - **Rated:** Informational. Reads the Microsoft 365 spending policies (`GET /beta/copilot/costManagement/spendingPolicies`, delegated `CopilotCostManagement-Policy.Read.All`): status, audience (all users or selected groups), billing method, monthly and per-user limit, the enabled services and the number of assigned groups. Only enabled policies are enforced, so services, groups and alerts are read for the first 100 enabled policies; the others are listed but not read further. A list that is cut is labeled Sample. When the policy list cannot be read, this one finding stands for the policies, Cowork access and the limits, and its Not verified result is High severity (the checklist rates spend controls High), so it can appear under Fix these first. How much of each policy's limit was used is not read: no usage report is split by spending policy, so the credits used by funding class (below) say how last month was funded and nothing is estimated.
  - **Do:** No action; informational.
  - **Learn:** [Managing AI experiences enabled by usage-based billing](https://learn.microsoft.com/en-us/copilot/implement/usage-based-billing-manage-copilot-credits); [Understand usage-based billing and cost management for Copilot Credits](https://learn.microsoft.com/en-us/copilot/plan/usage-based-billing-overview-copilot-credits); [Microsoft 365 Copilot Cost Management API overview](https://learn.microsoft.com/en-us/microsoft-365/copilot/extensibility/api/admin-settings/cost-management/overview)
- **15.2** **Copilot Cowork access**
  - **Rated:** Informational, because who may use Cowork is each customer's decision. Microsoft Learn says a spending policy that selects Cowork is what grants access to it, however small the credit limit is, and that the Cowork agent entry under Agents does not control access. The finding reads each enabled policy's services (`/spendingPolicies/{id}/serviceSettings`, where `cowork` is enabled) and, for group-scoped policies, its groups (`/assignedGroups`, delegated `CopilotCostManagement-Assignment.Read.All`), then reports one of four results: available to every user in the tenant (an enabled all-users policy selects Cowork, with a "Recommended" action), available to the members of the listed security groups (the evidence has one row per group, and a group can contain everyone, so confirm its membership), no enabled policy selects Cowork, or an audience that was not returned. A tenant that is only partly read is labeled Sample and the Detail says what was missed; a tenant whose services cannot be read is Not verified. A service list that is empty, or whose rows lack the service ID or state, counts as not read and is never taken as "Cowork is off" (Microsoft Learn says a policy always keeps at least one service enabled), a group-scoped policy with no groups returned says so instead of naming groups, and an empty policy list is reported as "returned none", not as proof that no policy exists. Cowork Browsing and Auto-apply new services are admin center settings that the API does not return.
  - **Do (optional):** confirm that every user should be able to use Cowork. To limit it to selected people, remove Cowork from the all-users spending policy and select it only in a group-scoped policy (Microsoft 365 admin center > Copilot > Cost Management > Configuration). A low credit limit does not block access. Shown only when an enabled all-users policy selects Cowork.
  - **Why:** A spending policy is what gives people access to Cowork, so who the policies cover is who can use it, however small the credit limit is.
  - **Learn:** [Determine access controls for Copilot Cowork](https://learn.microsoft.com/en-us/copilot/cowork/cowork-access); [Manage Copilot Cowork for your organization](https://learn.microsoft.com/en-us/copilot/cowork/cowork-admin-governance); [Copilot Cowork usage](https://learn.microsoft.com/en-us/microsoft-365/admin/activity-reports/cowork-usage-report)
- **15.2** **Spending policies with no monthly limit**
  - **Rated:** High. Warning when an enabled policy has no monthly limit and its billing methods include `payAsYouGo`, so the policy itself sets no cap other than the per-user limit (the evidence shows both limits). Otherwise Info: policies with no monthly limit that do not bill pay-as-you-go, or every enabled policy has a limit. It is never a Pass, because a limit does not show that the amount is right. A limit that is not a recognized quantity type is counted separately and never assumed unlimited. `billingMethods` is read as the text flags Microsoft Graph sends (`prepaidCredits,payAsYouGo`) or as the documented numbers (1 and 2), so pay-as-you-go is not missed.
  - **Do:** Set a monthly limit on each policy in the evidence (Microsoft 365 admin center > Copilot > Cost Management > Configuration, edit the policy, Spending limits), and turn on a threshold alert so admins are told before the limit is reached.
  - **Why:** Without a monthly limit, pay-as-you-go use can keep growing, so a limit is the control that keeps spending predictable.
  - **Learn:** [Managing AI experiences enabled by usage-based billing](https://learn.microsoft.com/en-us/copilot/implement/usage-based-billing-manage-copilot-credits); [Understand usage-based billing and cost management for Copilot Credits](https://learn.microsoft.com/en-us/copilot/plan/usage-based-billing-overview-copilot-credits); [Microsoft 365 Copilot Cost Management API overview](https://learn.microsoft.com/en-us/microsoft-365/copilot/extensibility/api/admin-settings/cost-management/overview)
- **15.2** **Spending policy alerts**
  - **Rated:** Informational. Reads each enabled policy's alert setting (`/spendingPolicies/{id}/emailThresholdSettings`) and counts the policies with a threshold alert turned on. Only HTTP 404 with the error code `itemNotFound` means no alert is configured (Microsoft Learn); any other failure, including a different 404, is "Not read" and never "no alert". The evidence lists the policies without a working alert and the ones whose alert could not be read. Alerts are notify-only: Microsoft Learn says thresholds notify recipients but do not increase limits or authorize consumption. Sample when only some policies could be read; Not verified when none could.
  - **Do (optional):** turn on a usage threshold alert with recipients on each enabled spending policy, so spending is noticed before the limit is reached (Microsoft 365 admin center > Copilot > Cost Management > Configuration). Shown only when an enabled policy is known to have no working alert.
  - **Why:** Alerts tell admins that spending is near the limit, so they hear about it before the limit is reached instead of after.
  - **Learn:** [Managing AI experiences enabled by usage-based billing](https://learn.microsoft.com/en-us/copilot/implement/usage-based-billing-manage-copilot-credits); [Understand usage-based billing and cost management for Copilot Credits](https://learn.microsoft.com/en-us/copilot/plan/usage-based-billing-overview-copilot-credits); [Microsoft 365 Copilot Cost Management API overview](https://learn.microsoft.com/en-us/microsoft-365/copilot/extensibility/api/admin-settings/cost-management/overview)
- **15.2** **Copilot Credits balance (Microsoft 365)**
  - **Rated:** Informational. The tenant credit balance by billing method (`GET /beta/copilot/costManagement/getTenantCreditBalance`, delegated `CopilotCostManagement.Read.All`): purchased, consumed and remaining credits and the time of the snapshot. Credits only, with no prices or invoices. Only the quantities the service returns are shown: Microsoft Learn says purchased credits are omitted for pay-as-you-go and remaining credits when there is no finite pool, and an omitted quantity is never shown as zero. Not verified when the call fails.
  - **Do:** No action; informational.
  - **Learn:** [Managing AI experiences enabled by usage-based billing](https://learn.microsoft.com/en-us/copilot/implement/usage-based-billing-manage-copilot-credits); [Understand usage-based billing and cost management for Copilot Credits](https://learn.microsoft.com/en-us/copilot/plan/usage-based-billing-overview-copilot-credits); [Microsoft 365 Copilot Cost Management API overview](https://learn.microsoft.com/en-us/microsoft-365/copilot/extensibility/api/admin-settings/cost-management/overview)
- **15.2** **Copilot Credits used by funding class (Microsoft 365)**
  - **Rated:** Informational (Low severity when Not verified). Reads the credits used in the last complete UTC calendar month by funding class (`GET /beta/copilot/costManagement/usageReports/fundingUsageRecords?month=YYYY-MM`, Microsoft Graph beta, preview; delegated `CopilotCostManagement-Reports.Read.All`, or `CopilotCostManagement.Read.All`, which the credit balance read already uses, with a role such as Billing Administrator or Global Reader): prepaid, pay-as-you-go, overage (use above the purchased pool, unbilled and not an invoiced charge) and non-billable, each with its share of the month and the time the service last synced the data. Credits only: Microsoft Learn says the usage reports return no currency, invoice, price or settlement amounts, so what the credits cost is in your agreement, in Azure Cost Management (pay-as-you-go is billed in Azure) and in the billing pages of the Microsoft 365 admin center. A funding class the service did not return is not shown and is never read as zero; an empty answer is "returned no funding rows", not zero use; an answer that is not in the documented shape (a row with no class or no number, or the same class twice) is Not verified. **How much of each spending policy's limit was used is not read**: no usage report is split by spending policy (they are by user, security group, service and funding class), and the balance of a user names a policy only for that one named user, so a used-against-limit figure would be an estimate and none is shown. The Spend and capacity page shows the same figures.
  - **Do:** No action; informational.
  - **Why:** Which credits were prepaid, pay-as-you-go, overage or non-billable shows whether the purchased pool fits real use, so spending is understood before an invoice arrives.
  - **Learn:** [costManagementFundingUsageRecord resource type](https://learn.microsoft.com/en-us/microsoft-365/copilot/extensibility/api/admin-settings/cost-management/resources/costmanagementfundingusagerecord); [Microsoft 365 Copilot usage reports overview (Cost Management API)](https://learn.microsoft.com/en-us/microsoft-365/copilot/extensibility/api/admin-settings/cost-management/usage-reports-overview); [Microsoft 365 Copilot Cost Management API overview](https://learn.microsoft.com/en-us/microsoft-365/copilot/extensibility/api/admin-settings/cost-management/overview)
- **15.3** **Dataverse capacity (database, file, log)**
  - **Rated:** Fail above 100% of any of the three capacity types, Warning above 85%, otherwise Pass.
  - **Do:** Reclaim storage (transcripts, audit, attachments) or purchase capacity; over-capacity can block backups and environment operations.
  - **Why:** Running out of Dataverse capacity blocks new data and can stop apps from working.
  - **Learn:** [Dataverse capacity-based storage](https://learn.microsoft.com/en-us/power-platform/admin/capacity-storage); [Tenant settings](https://learn.microsoft.com/en-us/power-platform/admin/tenant-settings)
- **15.3** **Storage warning thresholds configured**
  - **Rated:** Informational. The storage warning threshold documents the service returns.
  - **Do:** No action; informational.
  - **Learn:** [Dataverse capacity-based storage](https://learn.microsoft.com/en-us/power-platform/admin/capacity-storage); [Tenant settings](https://learn.microsoft.com/en-us/power-platform/admin/tenant-settings)

- **15.3** **Capacity availability status reported by the service**
  - **Rated:** Warning (High) when the service reports any capacity type, or the tenant as a whole, as `NotAvailable`; Info when a type is `AvailableByOverflow` (unused capacity of another type covers it); Pass when every status is `Available`. Read from the tenant capacity answer that the Dataverse capacity finding already uses (`GET licensing/tenantCapacity`), with no extra call and no extra permission. Nothing is raised when the answer carries no status. This is the service's own verdict, not a percentage worked out by the script, so it can differ from the Dataverse capacity finding above, which rates the same figures by percentage and is unchanged.
  - **Do:** Free up storage, delete environments nobody needs, or add capacity for the types that are not available (PPAC > Licensing > Capacity). Over-capacity can block backups, restores and new environments.
  - **Why:** The service reports whether each capacity type is covered, so a type that is not available is the one that can block backups, restores and new environments.
  - **Learn:** [Dataverse capacity-based storage](https://learn.microsoft.com/en-us/power-platform/admin/capacity-storage); [Extend Dataverse capacity for 45 days](https://learn.microsoft.com/en-us/power-platform/admin/extend-capacity)
- **15.4** **Licenses in warning or suspended state**
  - **Rated:** Warning when any license in the tenant capacity answer has units in a warning or suspended state (paid and trial together), or a `capabilityStatus` of Warning or Suspended; High when a suspended unit exists, otherwise Medium. Pass when none. A license that backs several capacity types is listed under each and is counted once, by SKU and service plan. Info when the answer lists no license details; Not verified when the call fails or the answer is not in the documented shape. The next lifecycle date is not used to raise anything, because it is also the renewal date of a subscription that renews on its own.
  - **Do:** Renew or replace the licenses in a warning or suspended state before the people and apps that depend on them lose access (Microsoft 365 admin center > Billing > Your products).
  - **Why:** A license in a warning or suspended state is no longer fully active, so the people and apps that depend on it can lose access if nobody renews or replaces it.
  - **Learn:** [What happens to my data and access when my Microsoft 365 for business subscription ends?](https://learn.microsoft.com/en-us/microsoft-365/commerce/what-if-my-subscription-expires?view=o365-worldwide); [View licensing and capacity recommendations](https://learn.microsoft.com/en-us/power-platform/admin/licensing-and-capacity-recommendations); [Licensing overview for Microsoft Power Platform](https://learn.microsoft.com/en-us/power-platform/admin/pricing-billing-skus)
- **15.4** **Temporary licenses ending soon**
  - **Rated:** Warning when a license the service marks as temporary, or the tenant-level temporary license, ends within 90 days (this script's own window); Pass otherwise, including when no temporary license is reported. A temporary license whose end date has passed is listed as Ended and not counted. Read from the same tenant capacity answer, with no extra call.
  - **Do:** Plan the permanent license or capacity before the end date so the services that rely on the temporary one are not interrupted (PPAC > Licensing).
  - **Why:** A temporary license ends on a fixed date, so what depends on it stops working unless a permanent license or capacity replaces it.
  - **Learn:** [Extend Dataverse capacity for 45 days](https://learn.microsoft.com/en-us/power-platform/admin/extend-capacity); [Licensing overview for Microsoft Power Platform](https://learn.microsoft.com/en-us/power-platform/admin/pricing-billing-skus)
- **15.4** **Apps and flows that use Premium connectors**
  - **Rated:** Informational. Counts the apps and flows whose connector list includes a connector that the connector catalog of the inventory marks as Premium, and lists them with the default environment first. The inventory lists the connectors an app or flow is built with, not the licenses of the people who use it, so the finding cannot say whether anyone is unlicensed and is never a gap. Custom connectors are not in the catalog and are not counted. Code apps, vibe apps and App Builder apps do not report connectors, and model-driven apps rarely do. Not raised when the connector catalog is empty.
  - **Do (optional):** confirm that everyone who runs these apps and flows holds a license that includes premium usage (for example Power Apps Premium, Power Automate Premium, or a per-app or per-flow plan), or replace the Premium connector with a standard one. Start with the default environment. Shown only when there are any.
  - **Why:** An app or flow that uses a Premium connector needs every person who runs it to hold a license that includes premium usage, so each one is a license decision that is easy to miss.
  - **Learn:** [Power Platform licensing FAQs](https://learn.microsoft.com/en-us/power-platform/admin/powerapps-flow-licensing-faq); [Licensing overview for Microsoft Power Platform](https://learn.microsoft.com/en-us/power-platform/admin/pricing-billing-skus); [Connector classification](https://learn.microsoft.com/en-us/power-platform/admin/dlp-connector-classification)

- **15.7** **Self-service purchase policy (MSCommerce)**
  - **Rated:** Only with `-UseAdminModules`; otherwise the item stays on the manual list. Pass when self-service purchase is Disabled or OnlyTrialsWithoutPaymentMethod for every Copilot and Power Platform product the MSCommerce module lists (Microsoft Copilot, Power Apps per user, Power Automate per user and Power Automate RPA, matched by product ID or name); Info with a "Recommended" action when any of them allows it. Not verified when the module is not installed, the computer is not running Windows, the sign-in fails, or the module returns no policy rows in the documented shape. The module has its own sign-in and no tenant parameter, so the result is for the tenant of the account that signed in to it, and the report lists that as a limitation. Also covers 2.7.
  - **Do (optional):** decide per product whether people may buy or try it without IT. To stop it, set AllowSelfServicePurchase to Disabled (or OnlyTrialsWithoutPaymentMethod) for the products in the evidence with Update-MSCommerceProductPolicy, or in Settings > Org settings > Services > Self-service trials and purchases in the Microsoft 365 admin center. Shown only when a product allows it.
  - **Why:** When people can buy licenses themselves, subscriptions and costs appear outside IT, so decide per product whether that is allowed.
  - **Learn:** [Use AllowSelfServicePurchase for the MSCommerce PowerShell module](https://learn.microsoft.com/en-us/microsoft-365/commerce/subscriptions/allowselfservicepurchase-powershell); [Manage self-service purchases and trials (for admins)](https://learn.microsoft.com/en-us/microsoft-365/commerce/subscriptions/manage-self-service-purchases-admins)

### 16. Compliance and privacy

*Why this area matters:* Regulators and customers ask where data lives, how long it stays, who processes it and how a person's data is found or deleted. Agents add new places where personal data can accumulate.

- **16.1** **Environment geography distribution**
  - **Rated:** Informational. Environments per geography.
  - **Do:** Confirm every geography is approved for the data it holds and review cross-geo generative AI data movement.
  - **Why:** Where data is stored and processed affects privacy and data-residency obligations.
  - **Learn:** [Choose the region when setting up an environment](https://learn.microsoft.com/en-us/power-platform/admin/regions-overview); [Move data across regions for Copilots and AI agents](https://learn.microsoft.com/en-us/power-platform/admin/geographical-availability-copilot); [Configure data movement across geographic locations](https://learn.microsoft.com/en-us/microsoft-copilot-studio/manage-data-movement-outside-us)
- **16.1** **Model data sharing with Microsoft disabled**
  - **Rated:** Medium. Pass when `powerPlatform.modelExperimentation.enableModelDataSharing` is false, otherwise Fail.
  - **Do:** Leave Power Automate Copilot data sharing off unless approved by privacy and legal.
  - **Why:** Sharing data with Microsoft for AI features is optional and should be a deliberate decision.
  - **Learn:** [FAQ: optional data sharing for Copilot AI features](https://learn.microsoft.com/en-us/power-platform/faqs-copilot-data-sharing); [Move data across regions for Copilots and AI agents](https://learn.microsoft.com/en-us/power-platform/admin/geographical-availability-copilot)
- **16.1** **Environment group rule: CrossGeoCopilotDataMovement**
  - **Rated:** Pass when at least one environment group rule set of this type exists, otherwise Info.
  - **Do:** No action; informational.
  - **Learn:** [Move data across regions for Copilots and AI agents](https://learn.microsoft.com/en-us/power-platform/admin/geographical-availability-copilot); [Configure data movement across geographic locations](https://learn.microsoft.com/en-us/microsoft-copilot-studio/manage-data-movement-outside-us); [Rules for environment groups](https://learn.microsoft.com/en-us/power-platform/admin/environment-groups-rules)
- **16.6** **Agents using external-service connectors**
  - **Rated:** Warning when an agent tool uses an external-service connector (SMTP, SFTP, Gmail, Dropbox and similar); otherwise Pass.
  - **Do:** Confirm each external connector is approved by data policy and reviewed for data exfiltration risk.
  - **Why:** Agents that use consumer or external connectors can send business data outside the organization.
  - **Learn:** [Connector classification](https://learn.microsoft.com/en-us/power-platform/admin/dlp-connector-classification); [Data policies](https://learn.microsoft.com/en-us/power-platform/admin/wp-data-loss-prevention); [Implement a data policy strategy](https://learn.microsoft.com/en-us/power-platform/guidance/adoption/dlp-strategy)

### 17. Resilience and lifecycle

*Why this area matters:* Business processes depend on apps, flows and agents long after their makers move on. Ownership, support and retirement planning prevent outages and abandoned risk.

- **17.6** **Resources using deprecated connectors**
  - **Rated:** Warning when apps or flows use connectors flagged as deprecated in the connector catalog. Only shown when found.
  - **Do:** Plan migration away from deprecated connectors before retirement.
  - **Why:** Deprecated connectors lose support, which eventually breaks the apps and flows that depend on them.
  - **Learn:** [Connector classification](https://learn.microsoft.com/en-us/power-platform/admin/dlp-connector-classification); [Data policies](https://learn.microsoft.com/en-us/power-platform/admin/wp-data-loss-prevention)
- **17.7** **Quarantined apps and flows**
  - **Rated:** Informational. Count of quarantined apps and flows.
  - **Do:** No action; informational.
  - **Learn:** [Quarantine agents with the Power Platform API](https://learn.microsoft.com/en-us/microsoft-copilot-studio/admin-api-quarantine); [Power Platform inventory](https://learn.microsoft.com/en-us/power-platform/admin/power-platform-inventory)
- **17.7** **Environment group rule: Lifecycle**
  - **Rated:** Pass when at least one environment group rule set of this type exists, otherwise Info.
  - **Do:** No action; informational.
  - **Learn:** [Rules for environment groups](https://learn.microsoft.com/en-us/power-platform/admin/environment-groups-rules); [Environment groups](https://learn.microsoft.com/en-us/power-platform/admin/environment-groups)

## Usage

### 18. Usage and adoption (highest used, not used)

*Why this area matters:* Usage shows where risk is concentrated and where it is wasted. The assets used most deserve the strongest controls; assets nobody uses add exposure and cost with no benefit.

- **18.1** **Advisor usage data**
  - **Rated:** Not verified when Advisor returned no usage data. It covers managed environments only, needs tenant-wide analytics, and can take up to 72 hours to populate.
  - **Do:** Turn on tenant-wide analytics and convert environments to Managed Environments, then re-run (data can take up to 72 hours).
  - **Why:** Usage shows where risk and value meet: heavily used assets deserve stronger controls, and unused ones are risk with no benefit.
  - **Learn:** [Actions overview (Advisor recommendations)](https://learn.microsoft.com/en-us/power-platform/admin/power-platform-advisor); [Usage insights](https://learn.microsoft.com/en-us/power-platform/admin/managed-environment-usage-insights); [Power Platform inventory](https://learn.microsoft.com/en-us/power-platform/admin/power-platform-inventory)
- **18.1** **Usage data sources available**
  - **Rated:** Informational. Which usage sources returned data in this run.
  - **Do:** Complement with PPAC analytics (Power Apps, Power Automate, Copilot Studio) for full per-app usage; the API exposes usage through Advisor, credit consumption and flow runs.
  - **Why:** Usage shows where risk and value meet: heavily used assets deserve stronger controls, and unused ones are risk with no benefit.
  - **Learn:** [Actions overview (Advisor recommendations)](https://learn.microsoft.com/en-us/power-platform/admin/power-platform-advisor); [Usage insights](https://learn.microsoft.com/en-us/power-platform/admin/managed-environment-usage-insights); [Power Platform inventory](https://learn.microsoft.com/en-us/power-platform/admin/power-platform-inventory)
- **18.1** **Adoption in the last 30 days**
  - **Rated:** Informational. For apps, flows and agents: how many exist, how many were created and how many were last modified in the last 30 days, and how many distinct accounts edited at least one item. These are documented inventory fields (`createdAt`, `lastModifiedAt`, `lastModifiedBy`), not usage. A kind that reports no last-modified date says Not reported, never 0. The accounts are the last modifiers of the edited items, so one person with two accounts counts twice and a service account that updates items counts as well. Raised whenever an inventory could be read.
  - **Do:** No action; informational.
  - **Why:** The number of new and edited items and of accounts that build them shows whether adoption is growing, and so where governance has to keep up.
  - **Learn:** [Power Platform inventory](https://learn.microsoft.com/en-us/power-platform/admin/power-platform-inventory); [Power Platform inventory API](https://learn.microsoft.com/en-us/power-platform/admin/inventory-api); [Usage insights](https://learn.microsoft.com/en-us/power-platform/admin/managed-environment-usage-insights)
- **18.1** **Usage recency of apps, flows and agents**
  - **Rated:** Informational, heuristic. Reads the inventory usage table once (type `microsoft.powerplatformusage/usagerecords`, one record per use with a resource ID and a last-used date, newest per item kept) and counts the items by last use: Active (30 days or less), Cooling off (31 to 90 days), Dormant (over 90 days) and No usage recorded, per kind. Microsoft Learn does not document this table, so the Detail says so, and the result is never a gap. Info when the table returns no records; Not verified when the call is refused (HTTP 401, 403 or 404) or the records have no resource ID and last-used date. An item is matched by its ID, so a flow that a solution imported into several environments keeps one ID and its use is counted for each copy. No usage recorded does not prove an item was never used. Skipped with `-SkipUsage`.
  - **Do:** No action; informational.
  - **Why:** Knowing which items are in use, cooling off or dormant tells you where to spend review effort and which items to retire.
  - **Learn:** [Power Platform inventory](https://learn.microsoft.com/en-us/power-platform/admin/power-platform-inventory); [Power Platform inventory API](https://learn.microsoft.com/en-us/power-platform/admin/inventory-api); [Usage insights](https://learn.microsoft.com/en-us/power-platform/admin/managed-environment-usage-insights)
- **18.2** **High-value apps (heavily used) flagged by Advisor**
  - **Rated:** High, heuristic. Warning when Advisor flags heavily used apps; otherwise Pass.
  - **Do:** Move heavily used apps out of the default environment into managed, solution-based environments with ALM, an owner and a backup owner.
  - **Why:** Usage shows where risk and value meet: heavily used assets deserve stronger controls, and unused ones are risk with no benefit.
  - **Learn:** [Actions overview (Advisor recommendations)](https://learn.microsoft.com/en-us/power-platform/admin/power-platform-advisor); [Usage insights](https://learn.microsoft.com/en-us/power-platform/admin/managed-environment-usage-insights); [Power Platform inventory](https://learn.microsoft.com/en-us/power-platform/admin/power-platform-inventory)
- **18.2** **Most-used assets that also carry open recommendations**
  - **Rated:** Informational. The top assets by unique users that also appear in an Advisor recommendation.
  - **Do:** Fix these first: high usage multiplies the impact of any security or ownership gap.
  - **Why:** Usage shows where risk and value meet: heavily used assets deserve stronger controls, and unused ones are risk with no benefit.
  - **Learn:** [Actions overview (Advisor recommendations)](https://learn.microsoft.com/en-us/power-platform/admin/power-platform-advisor); [Usage insights](https://learn.microsoft.com/en-us/power-platform/admin/managed-environment-usage-insights); [Power Platform inventory](https://learn.microsoft.com/en-us/power-platform/admin/power-platform-inventory)
- **18.2** **Widely shared apps (reach)**
  - **Rated:** Informational. Apps with the widest sharing (reach, not usage), read for the environments with the most apps (`-MaxAppSharingEnvironments`). The sharing read returns how many users and groups an app is shared with, not who they are: Microsoft documents the names only as one read for each app in the Power Platform administration PowerShell module (`Get-AdminPowerAppRoleAssignment`), which would mean one call for every app and would list people, so the names are not read.
  - **Do:** Treat widely shared apps as high-value: confirm ownership, managed environment, ALM and premium licensing.
  - **Why:** Usage shows where risk and value meet: heavily used assets deserve stronger controls, and unused ones are risk with no benefit.
  - **Learn:** [Actions overview (Advisor recommendations)](https://learn.microsoft.com/en-us/power-platform/admin/power-platform-advisor); [Usage insights](https://learn.microsoft.com/en-us/power-platform/admin/managed-environment-usage-insights); [Power Platform inventory](https://learn.microsoft.com/en-us/power-platform/admin/power-platform-inventory)
- **18.3** **Unused apps (no use in 60 days)**
  - **Rated:** High, heuristic. Warning when Advisor lists unused apps; Pass when none; Info when no unused-app scenario was returned.
  - **Do:** Notify owners, quarantine, and delete after a grace period; unused apps keep live connections and shared access. Convert environments to Managed Environments and turn on tenant-wide analytics so Advisor can report unused apps, or review usage in PPAC analytics.
  - **Why:** Usage shows where risk and value meet: heavily used assets deserve stronger controls, and unused ones are risk with no benefit.
  - **Learn:** [Actions overview (Advisor recommendations)](https://learn.microsoft.com/en-us/power-platform/admin/power-platform-advisor); [Usage insights](https://learn.microsoft.com/en-us/power-platform/admin/managed-environment-usage-insights); [Power Platform inventory](https://learn.microsoft.com/en-us/power-platform/admin/power-platform-inventory)
- **18.3** **Widely shared apps not modified for over `<N>` days**
  - **Rated:** Warning when apps shared with 10 or more users or groups were not modified for more than 365 days (`-StaleDays`); otherwise Pass.
  - **Do:** Confirm these are still used (Advisor or PPAC analytics) before leaving broad access in place.
  - **Why:** Usage shows where risk and value meet: heavily used assets deserve stronger controls, and unused ones are risk with no benefit.
  - **Learn:** [Actions overview (Advisor recommendations)](https://learn.microsoft.com/en-us/power-platform/admin/power-platform-advisor); [Usage insights](https://learn.microsoft.com/en-us/power-platform/admin/managed-environment-usage-insights); [Power Platform inventory](https://learn.microsoft.com/en-us/power-platform/admin/power-platform-inventory)
- **18.4** **Most-run flows**
  - **Rated:** Informational, sample. The busiest cloud flows in the look-back period, from a sample of flow run history (`-FlowRunSampleLimit`).
  - **Do:** For the busiest flows confirm solution-based delivery, a service identity, run-only access, error handling and licensing.
  - **Why:** Usage shows where risk and value meet: heavily used assets deserve stronger controls, and unused ones are risk with no benefit.
  - **Learn:** [Actions overview (Advisor recommendations)](https://learn.microsoft.com/en-us/power-platform/admin/power-platform-advisor); [Usage insights](https://learn.microsoft.com/en-us/power-platform/admin/managed-environment-usage-insights); [Power Platform inventory](https://learn.microsoft.com/en-us/power-platform/admin/power-platform-inventory)
- **18.5** **Flows with no runs or mostly failing**
  - **Rated:** Medium, sample. Warning when a sampled flow had no runs in the look-back period, or failed in at least half of 5 or more runs; otherwise Pass.
  - **Do:** Retire flows nobody triggers and fix or turn off flows that fail repeatedly; both leave connections and credentials active.
  - **Why:** Usage shows where risk and value meet: heavily used assets deserve stronger controls, and unused ones are risk with no benefit.
  - **Learn:** [Actions overview (Advisor recommendations)](https://learn.microsoft.com/en-us/power-platform/admin/power-platform-advisor); [Usage insights](https://learn.microsoft.com/en-us/power-platform/admin/managed-environment-usage-insights); [Power Platform inventory](https://learn.microsoft.com/en-us/power-platform/admin/power-platform-inventory)
- **18.5** **Flows not modified for over `<N>` days (proxy for dormant)**
  - **Rated:** Informational. Modification date is not a usage measure.
  - **Do:** No action; informational.
  - **Learn:** [Actions overview (Advisor recommendations)](https://learn.microsoft.com/en-us/power-platform/admin/power-platform-advisor); [Usage insights](https://learn.microsoft.com/en-us/power-platform/admin/managed-environment-usage-insights); [Power Platform inventory](https://learn.microsoft.com/en-us/power-platform/admin/power-platform-inventory)
- **18.6** **Highest Copilot credit consumers**
  - **Rated:** High. Informational. The agents that consumed the most Copilot credits in the look-back period.
  - **Do:** Confirm each top consumer has an owner, a cost center, authentication, an agent-level limit and a funded environment.
  - **Why:** Credit consumption shows which agents cost money and which are idle but still exposed.
  - **Learn:** [Manage Copilot Credits and capacity](https://learn.microsoft.com/en-us/power-platform/admin/manage-copilot-studio-copilot-credits-capacity); [Monitor agent performance](https://learn.microsoft.com/en-us/microsoft-copilot-studio/analytics-overview); [Govern Copilot Credit consumption](https://learn.microsoft.com/en-us/microsoft-copilot-studio/guidance/govern-credit-consumption)
- **18.7** **Published agents with no consumption**
  - **Rated:** High. Warning when a published agent shows no Copilot credit consumption in the look-back period; otherwise Pass.
  - **Do:** Confirm with owners, then unpublish or delete idle agents (especially any with open channels or no authentication).
  - **Why:** Credit consumption shows which agents cost money and which are idle but still exposed.
  - **Learn:** [Manage Copilot Credits and capacity](https://learn.microsoft.com/en-us/power-platform/admin/manage-copilot-studio-copilot-credits-capacity); [Monitor agent performance](https://learn.microsoft.com/en-us/microsoft-copilot-studio/analytics-overview); [Govern Copilot Credit consumption](https://learn.microsoft.com/en-us/microsoft-copilot-studio/guidance/govern-credit-consumption)
- **18.8** **Power Pages sites without traffic**
  - **Rated:** High, heuristic. Warning when Advisor lists sites with no traffic in 30 days; Pass when none; Info when no traffic scenario was returned. The High severity comes from the framework checklist, where it matches the Advisor recommendation's own High severity.
  - **Do:** Shut down or retire sites nobody visits; each one is an exposed endpoint.
  - **Why:** Usage shows where risk and value meet: heavily used assets deserve stronger controls, and unused ones are risk with no benefit.
  - **Learn:** [Actions overview (Advisor recommendations)](https://learn.microsoft.com/en-us/power-platform/admin/power-platform-advisor); [Usage insights](https://learn.microsoft.com/en-us/power-platform/admin/managed-environment-usage-insights); [Power Platform inventory](https://learn.microsoft.com/en-us/power-platform/admin/power-platform-inventory)
- **18.9** **Usage versus licensing recommendations**
  - **Rated:** Heuristic. Warning when Advisor lists licensing-related rows. Only shown when found.
  - **Do:** Review users and apps running without the required license in managed environments and reclaim idle licenses.
  - **Why:** Usage shows where risk and value meet: heavily used assets deserve stronger controls, and unused ones are risk with no benefit.
  - **Learn:** [Actions overview (Advisor recommendations)](https://learn.microsoft.com/en-us/power-platform/admin/power-platform-advisor); [Usage insights](https://learn.microsoft.com/en-us/power-platform/admin/managed-environment-usage-insights); [Power Platform inventory](https://learn.microsoft.com/en-us/power-platform/admin/power-platform-inventory)
- **18.9** **Microsoft Copilot licenses (purchased and assigned)**
  - **Rated:** Informational. Reads `GET /v1.0/subscribedSkus` (delegated `LicenseAssignment.Read.All` or `Directory.Read.All`) and counts the SKUs whose service plans include `M365_COPILOT_APPS`, `M365_COPILOT_TEAMS` or `M365_COPILOT_BUSINESS_CHAT`, so a bundle that includes Microsoft 365 Copilot (Microsoft 365 E7, for example) is found as well as the stand-alone license. The evidence shows the seats purchased, assigned and not assigned for each SKU, and its status. Seats are counted per SKU, so a person who holds two of these SKUs is counted twice, and assigned is not the same as used. The count is never used to decide who can use Cowork. Not verified when the SKUs cannot be read or none is returned.
  - **Do (optional):** compare the assigned seats with the Microsoft Copilot usage report in the Microsoft 365 admin center and reclaim the seats nobody uses. Shown whenever Copilot licenses are found.
  - **Why:** Licenses cost money whether or not they are used, so comparing what is bought and assigned with what is used finds seats to reclaim.
  - **Learn:** [License options for Microsoft Copilot](https://learn.microsoft.com/en-us/copilot/plan/copilot-license-options); [Microsoft Copilot usage report](https://learn.microsoft.com/en-us/microsoft-365/admin/activity-reports/microsoft-365-copilot-usage)
- **18.9** **Microsoft 365 Copilot seat activity**
  - **Rated:** Informational (Medium severity when Not verified), never a security gap: an idle seat is a cost to reclaim. After finding 18.9 has counted the assigned seats, reads the Microsoft 365 Copilot usage report (`GET /v1.0/copilot/reports/getMicrosoft365CopilotUsageUserDetail(period='D28')`, Microsoft Graph, delegated `Reports.Read.All` and one of the Microsoft Entra roles that Microsoft Learn lists for usage reports, such as Reports Reader or AI Administrator; `-SeatActivityDays` picks D7, D28, D90 or D180; `-SkipSeatActivity` leaves the read out), which lists everyone who held a Microsoft 365 Copilot license in the past 180 days with the date of the last activity. A person is active when the last activity is fewer than that many days before the report date. The assigned seats with no activity are the assigned seats minus the people who were active, reported as "at least" because the report also lists people who no longer hold a seat; the people with no activity are counted separately. Info with a "Recommended" action when any seat is idle, Pass when nobody in the report is idle. The evidence lists the people with no activity (name, account, last activity date), those with none on record first, up to `-EvidenceRowLimit`. When the tenant's report privacy setting conceals user names (Microsoft 365 admin center > Settings > Org settings > Services > Reports), only counts are reported and nobody is listed. A refused call (the default sign-in client may not carry `Reports.Read.All`), an answer that is not a CSV or JSON report in the documented shape, or an empty report although seats are assigned (the report can be up to 48 hours behind) is Not verified with the exact action to take. The read does not run when no Copilot seat is assigned. The Spend and capacity page shows the same counts in Seats assigned vs active.
  - **Do (optional):** check with the people with no activity that they no longer need Microsoft 365 Copilot, then reclaim or reassign their seats (Microsoft 365 admin center > Billing > Licenses, or the person's Licenses and apps tab under Users > Active users). Seats cost the same whether or not they are used; this is a cost to reclaim, not a security gap. Shown only when seats are idle.
  - **Why:** A seat that nobody uses costs the same as one that is used, so assigned seats with no activity are the cheapest cost to reclaim.
  - **Learn:** [getMicrosoft365CopilotUsageUserDetail (Microsoft Graph)](https://learn.microsoft.com/en-us/microsoft-365/copilot/extensibility/api/admin-settings/reports/copilotreportroot-getmicrosoft365copilotusageuserdetail); [Microsoft Copilot usage report](https://learn.microsoft.com/en-us/microsoft-365/admin/activity-reports/microsoft-365-copilot-usage); [License options for Microsoft Copilot](https://learn.microsoft.com/en-us/copilot/plan/copilot-license-options)
- **18.10** **Dormant asset summary**
  - **Rated:** Warning when any unused app or site was found, otherwise Info. Summarizes unused apps, sites, flows and agents.
  - **Do:** Run a monthly usage review: top 10 and bottom 10 per asset type, owner notification, quarantine, then retirement.
  - **Why:** Usage shows where risk and value meet: heavily used assets deserve stronger controls, and unused ones are risk with no benefit.
  - **Learn:** [Actions overview (Advisor recommendations)](https://learn.microsoft.com/en-us/power-platform/admin/power-platform-advisor); [Usage insights](https://learn.microsoft.com/en-us/power-platform/admin/managed-environment-usage-insights); [Power Platform inventory](https://learn.microsoft.com/en-us/power-platform/admin/power-platform-inventory)

## Findings the script adds when a step cannot run

- **varies** **Check failed: `<step>`**
  - **Rated:** Not verified. A check step threw an unexpected error; the run continues and the error message is recorded in the Detail. No recommendation is attached: read the message and the API call log in the appendix, then re-run or verify the item manually.
- **varies** **Any check, Not verified**
  - **Rated:** Not verified. The API call behind the check failed (permissions, a preview endpoint, or a feature the tenant does not have). The Detail shows the HTTP status and message.
  - **Do:** Check permissions or endpoint availability, then verify this item manually. When the call answered HTTP 200 but the answer was not in the shape the script expects, the recommendation says so instead: the service answered, so it is not a permission problem. Check `api-log.csv`, run the script again later (preview APIs can change), report the answer if it keeps happening, and verify the item manually.
- **9.1** (when the inventory has no agents) titled **Copilot Studio agents**
  - **Rated:** Informational. The inventory returned no Copilot Studio agents, so the agent step raises only this finding (`No agents in inventory`) and ends: the other findings of that step, which read the agent inventory, are not raised. If you expected agents, check the signed-in account, its role and the tenant (see [troubleshooting](troubleshooting.md)).
