# Publishing a run folder or the portfolio on an access-controlled site

Part of [PowerPlatformGOVerview](../README.md). A review run folder, and the [portfolio](portfolio.md) that ranks many of them, hold **sensitive data**: the names of people, environments, agents and customers, and what is weak about them. People often want one address that the right colleagues can open. This page says how to publish a run folder or `portfolio.html` on a host that **checks who is asking**, what each host can and cannot do, and what to leave out.

Every statement about a Microsoft product below was checked against Microsoft Learn on 20 December 2026, and the page names the Learn article. Where Learn does not say something, this page says so plainly and does not guess.

## The rules

1. **Never publish a run folder or a portfolio on a public site.** Not a public GitHub Pages site, not an Azure Storage static website that anyone can reach, not a link that works without signing in. The report names real people and shows where your estate is exposed. The repository's own walkthrough (`docs/index.html`, on GitHub Pages) is public because it holds only made-up data.
2. **Use `-Redact` for anything that leaves your organization.** Run the review with `-Redact` (see [Sharing a report safely](../README.md#sharing-a-report-safely)) and the portfolio with `-Redact` ([Sharing a redacted copy](portfolio.md#sharing-a-redacted-copy)). Publish the redacted copy, never the original. Redaction is best effort: read the files first.
3. **Publish a copy, not the working folder.** Leave out `_logs` (the run mode logs are not redacted), the `last-attempt.json` files, `partial` and checkpoint folders and any redaction map. See [What to copy and what to leave out](#what-to-copy-and-what-to-leave-out).
4. **No secret goes into a repository, a script or a config file.** That includes a deployment token, a storage account key and a shared access signature. Use an environment variable, a pipeline's protected variable, a secret store or a signed-in session.
5. **Test the access with an account that should not get in** (another tenant, a guest, a colleague outside the group) and from outside the network, before you tell anyone the address.

The pages work without a host: `report.html`, `executive-overview.html`, `drift-report.html` and `portfolio.html` are single files that load nothing from outside, so a file share, a ZIP or an attachment is a valid way to share them. A host only adds an address and an access check.

## Which host?

| Host | Shows the HTML in the browser | Who can open it | Needs | The catch |
|---|---|---|---|---|
| [SharePoint document library](#sharepoint-document-library) | **No, by default**: the browser downloads the file or shows its source | People you give access to the site (a group), with the controls of SharePoint | A site | Use it as a **file store**, not as a web host |
| [Azure Static Web Apps with Microsoft Entra sign-in](#azure-static-web-apps-with-microsoft-entra-sign-in) | Yes | Signed-in users who hold a role you assign (up to 25 by invitation), or your tenant with a custom Entra provider | Free plan for invitations; **Standard** for a custom Entra provider, a private endpoint or an IP restriction | The built-in sign-in lets **any Microsoft account** in, so a rule for the built-in `authenticated` role alone does not limit access to your organization |
| [Azure Storage static website behind a private endpoint](#azure-storage-static-website-behind-a-private-endpoint) | Yes | Anyone who can reach the private network: **no sign-in** | A storage account, a private endpoint for the website, public network access disabled | The static website feature supports only anonymous read: the network is the only gate |
| [An internal web server (IIS)](#an-internal-web-server-iis) | Yes | Domain users and groups you name (Windows authentication) | A Windows server with IIS | You run and patch it, and add the MIME mappings |

If you only need the leaders to read the result, the Word report and the PowerPoint deck (`-Format Docx,Pptx`) are ordinary Office files that a SharePoint library stores and opens like any other.

## SharePoint document library

**What Learn says.** SharePoint Online treats browser file handling as strict by default, and strict handling "adds headers that force the browser to download certain types of files" ([Set-SPOTenant](https://learn.microsoft.com/en-us/powershell/module/microsoft.online.sharepoint.powershell/set-spotenant?view=sharepoint-ps)). An `.html` file with script in a library is not run in the browser: it is downloaded or shown as raw content ([Permissive and strict browser file handling](https://learn.microsoft.com/en-us/sharepoint/dev/solution-guidance/security-permissivesetting), an article from 2018; the same behavior is described in [Browser file handling](https://learn.microsoft.com/en-us/sharepointmigration/migration-assessment-scan-browser-file-handling)). The one documented workaround, renaming the file to `.aspx`, needs the Add and Customize Pages permission, which nobody has on a modern site, and each edit marks the file as not executable again. Turning custom script on is an override that SharePoint switches off again within 24 hours, and script on a page runs with everything the visitor can reach ([Allow or prevent custom script](https://learn.microsoft.com/en-us/sharepoint/allow-or-prevent-custom-script), [Security considerations of allowing custom script](https://learn.microsoft.com/en-us/sharepoint/security-considerations-of-allowing-custom-script)). Do not turn it on for this.

**So treat a library as a file store.** Put the copy (or a ZIP of it) in a library that only the right group can open, and tell people to download it and open `portfolio.html` or `report.html` from their own disk: the pages are single files that need nothing from a server.

**Keep the access tight.**

- Give the group access to the **site**, not to a person at a time: site permissions give access to all the content of the site ([Sharing and permissions in the SharePoint modern experience](https://learn.microsoft.com/en-us/sharepoint/modern-experience-sharing-permissions)). A communication site is managed with its Owners, Members and Visitors groups; a team site through its Microsoft 365 group or Teams team.
- Share links of the type **People in your organization** or **Specific people**, never **Anyone**: an Anyone link works without signing in, and its use "can't be audited to a named user" ([Shareable links](https://learn.microsoft.com/en-us/sharepoint/shareable-links-anyone-specific-people-organization)). A People in your organization link works for signed-in members only and does not work for guests, but it can be forwarded to other members.
- To block or limit downloads on unmanaged devices, use the SharePoint policy that relies on Microsoft Entra Conditional Access ([Control access from unmanaged devices](https://learn.microsoft.com/en-us/sharepoint/control-access-from-unmanaged-devices)). It does not apply to Anyone links, and "limited" access is browser-only with no download, which would also stop people from saving the report.
- **Restricted access control** denies everyone outside a group you name, even people with earlier permissions or a shared link ([Restricted access control](https://learn.microsoft.com/en-us/sharepoint/restricted-access-control)). It is a SharePoint Advanced Management feature: check the [prerequisites](https://learn.microsoft.com/en-us/sharepoint/sharepoint-advanced-management-prerequisites) for your tenant.
- A sensitivity label on the **site** protects the container, but the files in it do not inherit the label, and file labeling in SharePoint is documented for Office and PDF files, not for `.html`, `.csv` or `.json` ([Sensitivity labels for Teams, groups and sites](https://learn.microsoft.com/en-us/purview/sensitivity-labels-teams-groups-sites), [Labels in SharePoint and OneDrive files](https://learn.microsoft.com/en-us/purview/sensitivity-labels-sharepoint-onedrive-files)).

**What Learn does not say** (so test it in your tenant): whether a modern library shows an `.html` file as a download or as a raw-source preview today, what a Page Viewer or Embed web part does with a library-hosted HTML file, and whether a Content-Security-Policy meta tag has any effect in the preview. No Learn page says that a library is "not meant to host websites"; the guidance above follows from the strict file handling.

## Azure Static Web Apps with Microsoft Entra sign-in

A static web app serves the HTML files and checks the user before it does. Read [the limit that matters first](#who-can-sign-in) before you choose a plan.

**Create it without a repository, and deploy a folder.** Learn documents a static web app created with no content and no GitHub link, and a deployment from a folder with the Static Web Apps CLI ([az staticwebapp](https://learn.microsoft.com/en-us/cli/azure/staticwebapp?view=azure-cli-latest), [Deploy with the Static Web Apps CLI](https://learn.microsoft.com/en-us/azure/static-web-apps/static-web-apps-cli-deploy)):

```powershell
az staticwebapp create -n <app-name> -g <resource-group>
az staticwebapp update -n <app-name> --sku Standard      # only when you need a Standard feature, see below
$env:SWA_CLI_DEPLOYMENT_TOKEN = '<deployment token>'     # from the portal or: az staticwebapp secrets list --name <app-name> --query "properties.apiKey"
swa deploy ./publish-copy
```

**The deployment token is a secret.** Learn says not to store it in a public repository; keep it in the environment variable (`SWA_CLI_DEPLOYMENT_TOKEN`) or the protected variables of your pipeline, never in a file you commit.

**Lock the whole app.** Rules live in `staticwebapp.config.json`. A rule that matches all routes and lists a role in `allowedRoles` locks the app, and a `401` override can send people to the Entra sign-in page, `/.auth/login/aad` ([Configure Azure Static Web Apps](https://learn.microsoft.com/en-us/azure/static-web-apps/configuration), [Authentication and authorization](https://learn.microsoft.com/en-us/azure/static-web-apps/authentication-authorization)). Roles are matched with OR: one matching role is enough. Route rules protect only requests that Static Web Apps serves. The file is limited to 20 KB. Learn says where the file belongs for a deployment from a workflow (the `app_location` folder, or the root of the `output_location` after a build step) and does not say it for `swa deploy`: put it at the root of the folder you deploy, then open the site from a browser that is not signed in and check that it sends you to the sign-in page.

```json
{
  "routes": [
    { "route": "/*", "allowedRoles": ["reviewer"] }
  ],
  "responseOverrides": {
    "401": { "statusCode": 302, "redirect": "/.auth/login/aad" }
  }
}
```

### Who can sign in

- **The built-in Entra provider is not limited to your organization.** Learn: "The preconfigured Microsoft Entra ID provider allows any Microsoft account to sign in." After sign-in every user is in the built-in `authenticated` role, so `allowedRoles: ["authenticated"]` alone lets any such account in. (Learn does not say whether "any Microsoft account" covers personal accounts, work or school accounts of every tenant, or both.)
- **Invitations assign a custom role** to named users. They work on every plan, for up to 25 users ([FAQ](https://learn.microsoft.com/en-us/azure/static-web-apps/faq), [Custom authentication](https://learn.microsoft.com/en-us/azure/static-web-apps/authentication-custom)); `az staticwebapp users invite` creates the link, and a link lasts at most seven days ([az staticwebapp users](https://learn.microsoft.com/en-us/cli/azure/staticwebapp/users?view=azure-cli-latest)). With the rule above, only a user who holds the `reviewer` role gets in, whichever Microsoft account signed in. Blocking a provider with a route rule stops people from accepting invitations for it.
- **To limit sign-in to your tenant, register a custom Entra provider.** Learn: "Restrict sign-in to a specific Microsoft Entra ID tenant by configuring a custom Microsoft Entra ID provider", and **custom authentication is available only in the Standard plan**. A custom registration turns off all the preconfigured providers. The registration goes in `staticwebapp.config.json`, and the client ID and the client secret come from application settings, never from the file ([Custom authentication](https://learn.microsoft.com/en-us/azure/static-web-apps/authentication-custom); the snippet is Learn's, version 2):

```json
{
  "auth": {
    "identityProviders": {
      "azureActiveDirectory": {
        "registration": {
          "openIdIssuer": "https://login.microsoftonline.com/<TENANT_ID>/v2.0",
          "clientIdSettingName": "AZURE_CLIENT_ID",
          "clientSecretSettingName": "AZURE_CLIENT_SECRET_APP_SETTING_NAME"
        }
      }
    }
  }
}
```

  Replace `<TENANT_ID>` with your tenant ID. `AZURE_CLIENT_ID` is the name of the application setting that holds the application (client) ID, and the value of `AZURE_CLIENT_SECRET_APP_SETTING_NAME` is the name of the application setting that holds the client secret. Learn also describes a way to avoid a client secret: the app registration trusts a user-assigned managed identity (workforce configurations only).
- **A single-tenant app registration still lets guests in.** Learn: "All user and guest accounts in your directory can use your application or API" ([Modify the accounts supported by an application](https://learn.microsoft.com/en-us/entra/identity-platform/howto-modify-supported-accounts)). To limit the app to named users or groups, require user assignment on the enterprise application ([Restrict your app to a set of users](https://learn.microsoft.com/en-us/entra/identity-platform/howto-restrict-your-app-to-a-set-of-users)); a Global Administrator is not subject to the assignment requirement.

### Network controls and limits

- A **private endpoint** takes the app off the public internet: a request from a public IP address gets a `403`, in production and staging. It needs the Standard plan, the app is then available only in the region of the virtual network, and it does not apply to deployments of new content ([Private endpoints](https://learn.microsoft.com/en-us/azure/static-web-apps/private-endpoint)). The page carries no preview or GA label for it, so check its status when you plan.
- An **IP restriction** (`networking.allowedIpRanges`, IPv4 CIDR blocks) denies every other address. It needs the Standard plan ([Configure Azure Static Web Apps](https://learn.microsoft.com/en-us/azure/static-web-apps/configuration)).
- **Password protection** is a preview feature and Learn calls it "lightweight" with a "limited level of security" ([Password protection](https://learn.microsoft.com/en-us/azure/static-web-apps/password-protection)). Do not use it for this data.
- The Free plan allows 250 MB per app and the Standard plan 500 MB, with up to 15,000 files ([Plans](https://learn.microsoft.com/en-us/azure/static-web-apps/plans), [Quotas](https://learn.microsoft.com/en-us/azure/static-web-apps/quotas)). A run folder holds many CSV files and a few HTML, Word and PowerPoint files; publish only what people need.
- `globalHeaders` can add response headers to every response, but the pages already carry their own Content-Security-Policy in a meta tag: do not add a stricter policy header, because the browser applies both and a policy that blocks inline script stops the report's filters and search.

## Azure Storage static website behind a private endpoint

**The static website feature cannot check who you are.** Learn: "A static website only supports anonymous read access for files in the $web container", and "AuthN and AuthZ are not supported". The files are "served through anonymous access requests and are available only through read operations", and there is no way to configure headers as part of the feature ([Static website hosting in Azure Storage](https://learn.microsoft.com/en-us/azure/storage/blobs/storage-blob-static-website)). Turning off anonymous access on the account or on the `$web` container does not change the website endpoint. The only gate is the **network**: the storage firewall and private endpoints apply to the website endpoint. If you need sign-in or headers, Learn points to Azure Static Web Apps (above).

**Make it private-only.**

1. Create a private endpoint for the **static website** sub-resource: the website needs its own private endpoint (a blob private endpoint does not cover it). The sub-resource is `web` (secondary `web_secondary`), and its private DNS zone is `privatelink.web.core.windows.net` ([Private endpoint DNS](https://learn.microsoft.com/en-us/azure/private-link/private-endpoint-dns), [Use private endpoints for Azure Storage](https://learn.microsoft.com/en-us/azure/storage/common/storage-private-endpoints)). Private endpoints are not available on general-purpose v1 accounts. The CLI call takes `--group-id` ([az network private-endpoint](https://learn.microsoft.com/en-us/cli/azure/network/private-endpoint?view=azure-cli-latest)); **no Learn page gives a complete example for a storage account**, so compose it from the documented syntax and check the result in the portal: `az network private-endpoint create --name <name> --resource-group <rg> --vnet-name <vnet> --subnet <subnet> --private-connection-resource-id <storage-account-resource-id> --group-id web --connection-name <connection>`.
2. **Disable public network access.** A private endpoint does not close the public endpoint by itself. Learn's command: `az storage account update --name <account> --resource-group <rg> --public-network-access Disabled`; traffic is then allowed only through a private endpoint, and clients in the endpoint's virtual network are always allowed ([Change the default network access rule](https://learn.microsoft.com/en-us/azure/storage/common/storage-network-security-set-default-access)). The firewall alternative is `--default-action Deny`.
3. **Upload with Microsoft Entra authorization, not the account key.** `az storage blob upload-batch` takes `--auth-mode login`, which Learn recommends over keys (leave it out and the CLI also tries the account key), and the role is **Storage Blob Data Contributor**; even the account owner needs a data role, and a new role assignment can take a few minutes ([Authorize access to blob data with the Azure CLI](https://learn.microsoft.com/en-us/azure/storage/blobs/authorize-data-operations-cli), [az storage blob](https://learn.microsoft.com/en-us/cli/azure/storage/blob?view=azure-cli-latest)). Learn's example for the static website is `az storage blob upload-batch -s <source-path> -d '$web' --account-name <account>`; add `--auth-mode login` and, to replace files on a later publish, `--overwrite true`. **Learn does not say** that an upload from outside the private network fails once public network access is disabled; plan to upload from a computer or a pipeline agent that reaches the private endpoint.
4. **Check the content type.** A file served with the wrong content type is downloaded instead of shown: the `.html` files must be `text/html` ([Host a static website](https://learn.microsoft.com/en-us/azure/storage/blobs/storage-blob-static-website-how-to)). Learn does not say whether `--content-type` applies to every file of an `upload-batch`, so look at one `.html` file after you upload.
5. **HTTPS.** New accounts require secure transfer by default, and then people must use the HTTPS endpoint ([Require secure transfer](https://learn.microsoft.com/en-us/azure/storage/common/storage-require-secure-transfer)). A custom domain with HTTPS needs Azure CDN, and direct custom-domain mapping is HTTP only ([Custom domain](https://learn.microsoft.com/en-us/azure/storage/blobs/storage-custom-domain-name)); keep the default `web.core.windows.net` address.

**What Learn does not say:** a Content-Security-Policy on the static website (it is not mentioned; the pages carry their own in a meta tag); and whether premium block blob accounts can have a private endpoint (the static website how-to allows them, and the Private Link overview says GPv2 only). Learn also describes Azure Front Door Premium reaching a static website privately over Private Link, with the sub-resource type `web` ([Front Door and a static website](https://learn.microsoft.com/en-us/azure/frontdoor/how-to-enable-private-link-storage-static-website)); that page does not mention headers or sign-in. Because nobody is asked who they are, **anyone on that network can open the files**: use it only when the network itself is the boundary you trust.

## An internal web server (IIS)

For a server on the corporate network, put the pages in a site that asks for a Windows sign-in and only lets the people you name in.

1. **Windows authentication, no anonymous.** Install the Windows authentication role service (the default IIS installation does not include it), disable Anonymous authentication for the site, then enable Windows authentication ([Windows authentication](https://learn.microsoft.com/en-us/iis/configuration/system.webserver/security/authentication/windowsauthentication/), [Anonymous authentication](https://learn.microsoft.com/en-us/iis/configuration/system.webserver/security/authentication/anonymousauthentication)):

   Learn's AppCmd form:

   ```cmd
   appcmd.exe set config "<site>" -section:system.webServer/security/authentication/anonymousAuthentication /enabled:"False" /commit:apphost
   appcmd.exe set config "<site>" -section:system.webServer/security/authentication/windowsAuthentication /enabled:"True" /commit:apphost
   ```

   Learn: Windows authentication "is best suited for an intranet environment".
2. **Authorization for the people you name.** Install the URL authorization module, remove the default allow-all rule and add an Allow rule for a group, written `<domain>\<group>` ([Authorization](https://learn.microsoft.com/en-us/iis/configuration/system.webserver/security/authorization/), [IIS URL Authorization](https://learn.microsoft.com/en-us/iis/manage/configuring-security/understanding-iis-url-authorization)). In the `web.config` of the site:

   ```xml
   <system.webServer>
     <security>
       <authorization>
         <remove users="*" roles="" verbs="" />
         <add accessType="Allow" users="" roles="CONTOSO\ReviewPortfolioReaders" />
       </authorization>
     </security>
   </system.webServer>
   ```

   Use this IIS section. The `<allow>` and `<deny>` form belongs to ASP.NET's `system.web/authorization`, and that module runs only for requests that a managed handler serves, so it would not protect static `.html` files unless IIS is configured otherwise (the IIS article says so; it does not list the settings).
3. **MIME types.** IIS does not return a file type that has no mapping, and answers HTTP 404.3 ([MIME map](https://learn.microsoft.com/en-us/iis/configuration/system.webserver/staticcontent/mimemap), [HTTP status codes in IIS](https://learn.microsoft.com/en-us/troubleshoot/developer/webapps/iis/health-diagnostic-performance/http-status-code)). Learn does not list whether `.json`, `.csv`, `.docx` or `.pptx` are mapped by default: if a file answers 404.3, add a mapping for its extension.
4. **Require SSL.** Learn's setting `Ssl` makes the site require SSL ([Access](https://learn.microsoft.com/en-us/iis/configuration/system.webserver/security/access)). The Windows authentication page does not itself recommend HTTPS; the general IIS guidance is that SSL protects confidential information sent between a client and a server ([Plan application security](https://learn.microsoft.com/en-us/iis/application-frameworks/scenario-build-an-aspnet-website-on-iis/planning-step-4-plan-application-security)), which is what this data is.

## What to copy and what to leave out

A run folder holds the reports, CSV files with names (`makers.csv`, `owner-outreach.csv`, `privileged-access.csv`), `findings.json` and `api-log.csv`. Publishing a run folder publishes **all of it**, so limit the audience with the host's access control, and publish only the runs that people need.

The links in `portfolio.html` are relative, so they work only when the portfolio and the run folders keep their layout: publish the root of the tenants, minus what must stay private. With the tool that ships with Windows, `robocopy` (`/e` copies the subfolders, `/xd` leaves out folders and `/xf` files, [robocopy](https://learn.microsoft.com/en-us/windows-server/administration/windows-commands/robocopy)):

```cmd
robocopy D:\ppcs D:\ppcs-publish /e /xd _logs partial /xf last-attempt.json *.tmp
```

| Leave out | Why |
|---|---|
| `_logs\` | The run mode logs are **not redacted**: they hold the signed-in account, the tenant and finding titles. |
| `last-attempt.json` | It names the tenant and the customer of every attempt. |
| `partial\` and checkpoint folders (`ppcs-checkpoint*`) | A stopped run's findings, and a checkpoint that holds real names even when the run used `-Redact`. |
| A redaction map (`-RedactionMapPath`) | It maps every pseudonym back to the real name. |
| `tenants.json` and anything with a secret | A tenant file has no secret, but it lists your customers. |

For a copy that leaves the organization, do not copy run folders at all: publish the **redacted portfolio** (`portfolio.html` with `-Redact`, which has no links and no folder names) or the redacted run folder of one tenant.

## Before you tell anyone the address

- [ ] The host asks who is asking, or the network is the boundary you trust (the Storage static website).
- [ ] An account that should not get in cannot: a guest, another tenant, a colleague outside the group, and a person outside the network.
- [ ] No `Anyone` link and no public container exists; the address is not in a public repository.
- [ ] `_logs`, `last-attempt.json`, `partial`, checkpoint folders and the redaction map are not in the copy.
- [ ] Anything that leaves the organization is redacted, and you read it.
- [ ] You know how a published run is removed or replaced when it goes out of date.
