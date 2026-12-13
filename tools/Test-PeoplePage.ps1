#requires -Version 7.0
<#
.SYNOPSIS
    Checks the People and access page, its CSV file and its Word and PowerPoint sections, and the Agents and Environments additions, against made-up tenants.

.DESCRIPTION
    Loads Invoke-PPCSReview.ps1 without a tenant (PPCS_DOTSOURCE), answers every web call from a mock and checks that:
      1. the real steps (Test-Entra, Test-Dataverse, Test-DataverseAccess, Test-DataverseApplicationUser) hand the right holders to the People model: direct and through a team,
         standing and PIM eligible, guests, application users, teams and groups, each person counted once however many places they appear in, an eligible account with no
         name kept apart, and the member count of a team kept when two checks list the same team;
      2. nothing is claimed that was not read: no source at all (no page), Dataverse not read, an environment that refused the read, a team list cut, an Entra role or the
         PIM read refused, a skipped step. A count that is only a floor carries a plus sign, and a source that was not read says Not read, never 0;
      3. hostile text (script tags, event handlers, quotes, formulas, control characters, emoji, very long values) is encoded or neutralized in report.html,
         privileged-access.csv, report.docx and report.pptx, and the page keeps its Content-Security-Policy hashes and its two inline scripts;
      4. the page works without JavaScript, every in-page link points at an element, every register row has the data attributes the filters read, and the filter script
         builds no HTML from data;
      5. the numbers agree across the page, the CSV file, the Word report, the PowerPoint deck and run-summary.json, and -Format is honored;
      6. -Redact leaves no real name, account, team or environment in any file and the post-write redaction check reads the new file;
      7. the Agents and Environments additions: new columns are appended and nothing else changes, preview fields are Not reported and never worked out, the risk
         score does not change, the Entra Agent ID KPI counts, environments show separate columns and link to their Data policies row and to their findings;
      8. a large tenant (20,000 rows by default, 100,000 with -Full) is modeled, written and rendered in a reasonable time and size.
    It exits with code 1 when anything is wrong. It runs in CI.

.PARAMETER Full
    Builds the large tenant at 100,000 register rows. Without it the large tenant has 20,000 rows, which keeps CI fast.

.PARAMETER KeepReportPath
    Folder to write the reports to (and keep) so you can open them in a browser. Without it the files are written to a temporary folder and deleted.

.EXAMPLE
    .\tools\Test-PeoplePage.ps1
#>
[CmdletBinding()]
param([string]$ScriptPath, [string]$KeepReportPath, [switch]$Full)

$ErrorActionPreference = 'Stop'
$toolsDir = if ($PSScriptRoot) { $PSScriptRoot } else { Split-Path -Parent $MyInvocation.MyCommand.Path }
if (-not $ScriptPath) { $ScriptPath = Join-Path (Split-Path -Parent $toolsDir) 'Invoke-PPCSReview.ps1' }

$env:PPCS_DOTSOURCE = '1'
. $ScriptPath 3>$null
$script:Auth.TenantGuid = '00000000-0000-0000-0000-000000000000'
Add-Type -AssemblyName System.IO.Compression
Add-Type -AssemblyName System.IO.Compression.FileSystem

$failures = New-Object System.Collections.Generic.List[string]
$checks = 0
function Assert-That {
    param([bool]$Condition, [string]$Message)
    $script:checks++
    if (-not $Condition) { $script:failures.Add($Message) }
}

# ---- the network: Graph and three Dataverse environments answer from tables; everything else answers with an empty list
if (-not ('FakeHttpException' -as [type])) {
    Add-Type -TypeDefinition @'
public class FakeHttpResponse { public int StatusCode; }
public class FakeHttpException : System.Exception {
    public FakeHttpResponse Response;
    public FakeHttpException(int code) : base("HTTP " + code) { Response = new FakeHttpResponse(); Response.StatusCode = code; }
}
'@
}
$GA = '62e90394-69f5-4237-9190-012177145e10'; $PPA = '11648597-926c-4cf3-9c36-bcebb0ba8dcc'
$pid1 = @{
    alice = 'a1111111-1111-4111-8111-000000000001'; bob = 'a1111111-1111-4111-8111-000000000002'; glass = 'a4444444-4444-4444-8444-000000000001'
    auto = 'a3333333-3333-4333-8333-000000000001'; nobody = 'a5555555-5555-4555-8555-000000000001'
}
$t1 = '11111111-aaaa-4aaa-8aaa-000000000001'; $t2 = '11111111-aaaa-4aaa-8aaa-000000000002'; $t3 = '11111111-aaaa-4aaa-8aaa-000000000003'
$g2 = 'c3333333-3333-4333-8333-000000000002'; $g1 = 'c3333333-3333-4333-8333-000000000001'
function New-DvUser {
    param([string]$Name, [string]$Upn, [string]$AppId = '', [bool]$Disabled = $false, [string[]]$Roles = @())
    $o = [ordered]@{ fullname = $Name; domainname = $Upn; isdisabled = $Disabled; accessmode = $(if ($AppId) { 4 } else { 0 }); applicationid = $(if ($AppId) { $AppId } else { $null }); systemuserid = [guid]::NewGuid().ToString() }
    if ($Roles.Count -gt 0) { $o['systemuserroles_association'] = @($Roles | ForEach-Object { @{ name = $_ } }) }
    return $o
}
$alice = New-DvUser 'Alice Admin' 'alice@contoso.test'; $bob = New-DvUser 'Bob Builder' 'bob@contoso.test'; $dave = New-DvUser 'Dave Dev' 'dave@contoso.test'
$erin = New-DvUser 'Erin Maker' 'erin@contoso.test'; $frank = New-DvUser 'Frank Maker' 'frank@contoso.test'; $hana = New-DvUser 'Hana Reader' 'hana@contoso.test'
$gina = New-DvUser 'Gina Guest' 'gina_ext#EXT#@contoso.test'
$pipeline = New-DvUser 'Pipeline SP' '' 'f0000000-0000-4000-8000-000000000001'
$dvData = @{
    1 = @{
        SysAdmins = @($alice, $bob, (New-DvUser 'Carl Disabled' 'carl@contoso.test' -Disabled $true), $pipeline)
        AccessRoles = @(
            @{ name = 'System Administrator'; systemuserroles_association = @($alice, $bob, $pipeline, (New-DvUser 'Old SP' '' 'f0000000-0000-4000-8000-000000000009' -Disabled $true)) }
            @{ name = 'Environment Maker'; systemuserroles_association = @($frank) }
            @{ name = 'System Customizer'; systemuserroles_association = @($bob) }
        )
        Teams = @(
            @{ teamid = $t1; name = 'Platform admins'; teamtype = 0; membershiptype = 1; isdefault = $false; azureactivedirectoryobjectid = $null; teamroles_association = @(@{ name = 'System Administrator' }) }
            @{ teamid = $t2; name = 'Makers'; teamtype = 2; membershiptype = 1; isdefault = $false; azureactivedirectoryobjectid = $g1; teamroles_association = @(@{ name = 'Environment Maker' }) }
            @{ teamid = $t3; name = 'Transcript readers'; teamtype = 3; membershiptype = 1; isdefault = $false; azureactivedirectoryobjectid = $g2; teamroles_association = @(@{ name = 'Bot Transcript Viewer' }) }
        )
        Members = @{ $t1 = @($dave, $alice); $t2 = @($erin, $gina); $t3 = @() }
        Counts = @(@{ t = $t1; n = 2 }, @{ t = $t2; n = 2 }, @{ t = $t3; n = 6 })
        Guests = @(@{ fullname = 'Gina Guest'; domainname = 'gina_ext#EXT#@contoso.test'; teammembership_association = @(@{ teamid = $t2 }) })
        Viewers = @($hana)
        ViewerTeams = @(@{ teamid = $t3; name = 'Transcript readers'; teamtype = 3; azureactivedirectoryobjectid = $g2 })
        AppUsers = @(
            (New-DvUser 'Pipeline SP' '' 'f0000000-0000-4000-8000-000000000001' -Roles @('System Administrator'))
            (New-DvUser 'Studio SP' '' 'f0000000-0000-4000-8000-000000000002' -Roles @('Bot Contributor'))
            (New-DvUser 'Old SP' '' 'f0000000-0000-4000-8000-000000000009' -Disabled $true -Roles @('System Administrator'))
        )
    }
    2 = @{
        SysAdmins = @($alice); AccessRoles = @(@{ name = 'System Administrator'; systemuserroles_association = @($alice) }); Teams = @(); Members = @{}; Counts = @(); Guests = @(); Viewers = @(); ViewerTeams = @()
        AppUsers = @((New-DvUser 'Pipeline SP' '' 'f0000000-0000-4000-8000-000000000001' -Roles @('System Administrator')))
    }
}
$dvFail = @{}
function Get-MockBody {
    param([string]$U)
    if ($U -match 'graph\.microsoft\.com/v1\.0/roleManagement/directory/roleAssignments') {
        if ($U -match $GA) {
            return @{ value = @(
                    @{ principal = @{ '@odata.type' = '#microsoft.graph.user'; id = $pid1.alice; displayName = 'Alice Admin'; userPrincipalName = 'alice@contoso.test' } }
                    @{ principal = @{ '@odata.type' = '#microsoft.graph.group'; id = $pid1.glass; displayName = 'Break glass'; userPrincipalName = $null } }
                    @{ principal = @{ '@odata.type' = '#microsoft.graph.servicePrincipal'; id = $pid1.auto; displayName = 'Automation SP'; userPrincipalName = $null } }
                ) }
        }
        if ($U -match $PPA) { return @{ value = @(@{ principal = @{ '@odata.type' = '#microsoft.graph.user'; id = $pid1.alice; displayName = 'Alice Admin'; userPrincipalName = 'alice@contoso.test' } }) } }
        return 403
    }
    if ($U -match 'roleEligibilitySchedules') {
        if ($U -match $GA) { return @{ value = @(@{ principalId = $pid1.bob }, @{ principalId = $pid1.nobody }) } }
        return @{ value = @() }
    }
    $m = [regex]::Match($U, '^https://org(\d)\.crm\.dynamics\.com')
    if (-not $m.Success) { return '{"value":[]}' }
    $n = [int]$m.Groups[1].Value
    if ($n -eq 3) { return 403 }
    $d = $dvData[$n]
    if ($U -match '/organizations\?') { return @{ value = @(@{ name = "org$n"; isauditenabled = $true; isuseraccessauditenabled = $true; isreadauditenabled = $false; auditretentionperiodv2 = -1 }) } }
    if ($U -match '/roles\?.*Bot Transcript Viewer') { return @{ value = @(@{ name = 'Bot Transcript Viewer'; systemuserroles_association = @($d.Viewers); teamroles_association = @($d.ViewerTeams) }) } }
    if ($U -match "/roles\?.*name eq 'Environment Maker'") { if ($dvFail["$n|access"]) { return 403 }; return @{ value = $d.AccessRoles } }
    if ($U -match "/roles\?.*filter=name eq 'System Administrator'&") { return @{ value = @(@{ name = 'System Administrator'; systemuserroles_association = @($d.SysAdmins) }) } }
    if ($U -match '/teams\?.*teamroles_association/any') { return @{ value = @($d.Teams) } }
    if ($U -match '/teams\?.*teamtype ne 1') { return @{ value = @($d.Teams) } }
    if ($U -match 'teamtype eq 1') { return @{ value = @(); '@odata.count' = 0 } }
    if ($U -match 'teams\(([0-9a-f-]+)\)/teammembership_association') { return @{ value = @($d.Members[$Matches[1]]) } }
    if ($U -match 'teammemberships\?fetchXml') { return @{ value = @($d.Counts) } }
    if ($U -match 'systemusers\?.*EXT') { return @{ value = @($d.Guests) } }
    if ($U -match 'systemusers\?.*applicationid ne null') { if ($dvFail["$n|appusers"]) { return 403 }; return @{ value = @($d.AppUsers) } }
    return '{"value":[]}'
}
function Get-AccessTokenFor { param([string]$Resource) 'fake-token' }
function Invoke-WebRequest {
    [CmdletBinding()]
    param([string]$Uri, [string]$Method = 'GET', $Headers, [switch]$UseBasicParsing, $Body, $ContentType, [int]$TimeoutSec)
    $body = Get-MockBody ([uri]::UnescapeDataString($Uri))
    if ($body -is [int]) { throw (New-Object FakeHttpException($body)) }
    $json = if ($body -is [string]) { $body } else { ConvertTo-Json -InputObject $body -Depth 20 -Compress }
    return [pscustomobject]@{ StatusCode = 200; Content = $json }
}

# ---- builders
function New-Env {
    param([string]$Id, [string]$Name, [string]$Type, [bool]$Dataverse = $true, [bool]$Managed = $false, [string]$SecurityGroupId = '', [string]$Host1 = '')
    $url = ''
    if ($Dataverse) { $url = $(if ($Host1) { "https://$Host1.crm.dynamics.com" } else { "https://$Id.crm.dynamics.com" }) }
    [pscustomobject]@{
        Id = $Id; Name = $Name; Type = $Type; IsManaged = $Managed; GroupId = ''; Group = ''; CreatedById = ''; CreatedAt = '2025-01-01'; LastModifiedAt = ''; Url = $url; DataverseId = $(if ($Dataverse) { "dv-$Id" } else { '' })
        SecurityGroupId = $SecurityGroupId; Apps = 1; Flows = 1; Agents = 1; Sites = 0; Retention = 'P7D'; State = 'Ready'; Geo = 'US'; Location = 'unitedstates'; Cmk = $false; Vnet = $false
    }
}
function Initialize-State {
    $script:Findings.Clear(); $script:Limitations.Clear(); $script:ApiLog.Clear(); $script:Usage.Clear(); $script:Kpi.Clear(); $script:EnvFacts = @{}; $script:EnvMap = @{}
    $script:OwnerNames.Clear(); $script:OwnerUpns.Clear(); $script:CoverageRecords.Clear(); $script:AgentView = @(); $script:DeepAgentRows = @(); $script:AgentAccess = @{}; $script:OrphanedAssets = @(); $script:AgentCredits = @{}
    $script:PolicyModel = $null; $script:Inventory = $null; $script:DataPolicyResult = $null; $script:AdminPrincipalIds = @{}
    $script:AccessRows.Clear(); $script:AccessSource = @{}; $script:AccessEnvRead = @{}; $script:AccessLevelOf = @{}; $script:PeopleModel = $null; $script:DvTeams = @{}; $script:DvTeamMembers = @{}; $script:DvMemberFailures = @{}
    $script:Redaction.Active = $false
}
# Records that steps read an environment, as the real steps do while they run (for state a test builds without running them).
function Set-EnvRead {
    param($Env, [string[]]$Source)
    foreach ($s in $Source) { $script:AccessEnvRead["$s|$(([string]$Env.Id).ToLower())"] = $true }
}
function New-Result { param($Rows) [pscustomobject]@{ Ok = $true; Status = 200; Error = $null; Data = @($Rows); Truncated = $false } }
function Get-Ledger { param($Model, [string]$Key) @($Model.Ledger | Where-Object { $_.Key -eq $Key })[0] }
function Get-Source { param($Model, [string]$Id) @($Model.Sources | Where-Object { $_.Id -eq $Id })[0] }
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
function Get-PageHtml {
    param([string]$Html, [string]$Id)
    $i = $Html.IndexOf("<section class='panel' id='$Id'>")
    if ($i -lt 0) { return '' }
    $j = $Html.IndexOf("<div class='rpage'", $i + 10)
    if ($j -lt 0) { $j = $Html.Length }
    return $Html.Substring($i, $j - $i)
}
# The Word and PowerPoint parts the real functions build, without writing a file.
function Get-DocxPartXml {
    param([scriptblock]$Build)
    $script:DocxLinks = [ordered]@{}
    $script:DocxState = @{ Height = 0.0; Pages = 0; Bookmark = 0; Toc = (New-Object System.Collections.ArrayList); Tables = 0; Mute = $false; RowLines = 1; ExtraHeight = 0 }
    return [string](& $Build)
}
function Get-PptxSlideXml {
    param([scriptblock]$Build)
    $script:PptxDeck = @{ Slides = (New-Object System.Collections.ArrayList); Info = [pscustomobject]@{ Title = 'Test deck' } }
    Initialize-PptxSlide
    & $Build
    return [string]$script:PptxDeck.Slides[0].Xml
}
# The text of an Office part, with the markup removed.
function Get-XmlText {
    param([string]$Xml)
    return (@([regex]::Matches($Xml, '<(?:w|a):t(?: [^>]*)?>([^<]*)</(?:w|a):t>') | ForEach-Object { [System.Net.WebUtility]::HtmlDecode($_.Groups[1].Value) }) -join ' ')
}
# The table rows of a Word part whose text matches a pattern, as the text of each row's cells.
function Get-DocxRowText {
    param([string]$Xml, [string]$Pattern)
    return @([regex]::Matches($Xml, '<w:tr>.*?</w:tr>', 'Singleline') | ForEach-Object { Get-XmlText $_.Value } | Where-Object { $_ -match $Pattern })
}

# ---- 1: the real steps hand the right holders to the model
Initialize-State
$prod1 = New-Env 'e0000000-0000-4000-8000-000000000001' 'Prod One' 'Production' -Host1 'org1'
$sand2 = New-Env 'e0000000-0000-4000-8000-000000000002' 'Sand Two' 'Sandbox' -Host1 'org2'
$prod3 = New-Env 'e0000000-0000-4000-8000-000000000003' 'Prod Three' 'Production' -Host1 'org3'
$noDv = New-Env 'e0000000-0000-4000-8000-000000000004' 'No Dataverse' 'Developer' $false
foreach ($e in @($prod1, $sand2, $prod3, $noDv)) { $script:EnvMap[$e.Id] = $e }
$script:OwnerNames[$pid1.bob] = 'Bob Builder'; $script:OwnerUpns[$pid1.bob] = 'bob@contoso.test'
$script:OwnerNames[$pid1.alice] = 'Alice Admin'; $script:OwnerUpns[$pid1.alice] = 'alice@contoso.test'
$envMap = $script:EnvMap
Test-Entra
Test-Dataverse -EnvMap $envMap
Test-DataverseAccess -EnvMap $envMap
Test-DataverseApplicationUser -EnvMap $envMap
$rows1 = @($script:AccessRows)
Assert-That (@($script:Findings | Where-Object { $_.Title -like 'Check failed*' }).Count -eq 0) 'No step should stop while it hands holders to the People model.'
Assert-That (@($rows1 | Where-Object { $_.Source -eq '2.1' -and $_.Role -eq 'Global Administrator' }).Count -eq 3) 'Global Administrator should hand over its three standing holders (a person, a group and an application).'
Assert-That (@($rows1 | Where-Object { $_.Source -eq '2.2' }).Count -eq 2 -and @($rows1 | Where-Object { $_.Source -eq '2.2' -and $_.Principal }).Count -eq 0) 'The two eligible accounts should come as account IDs only, with no name.'
Assert-That (@($rows1 | Where-Object { $_.Source -eq '6.1' -and $_.EnvId -eq $prod1.Id }).Count -eq 3 -and @($rows1 | Where-Object { $_.Source -eq '6.1' -and $_.How -eq 'Via team' -and $_.Principal -eq 'Dave Dev' -and $_.Team -eq 'Platform admins' }).Count -eq 1) 'Prod One: Alice and Bob directly and Dave through the Platform admins team (Alice, who is also in the team, is counted once; the disabled user and the application are not System Administrators here).'
Assert-That ($script:EnvFacts[$prod1.Id.ToLower()]['SysAdmins'] -eq 3 -and $script:EnvFacts[$sand2.Id.ToLower()]['SysAdmins'] -eq 1) 'The System Administrator counts of the check should be unchanged by the capture.'
Assert-That (@($rows1 | Where-Object { $_.Source -eq '3.3' -and $_.EnvId -eq $prod1.Id }).Count -eq 4 -and @($rows1 | Where-Object { $_.Source -eq '3.3' -and $_.Kind -eq 'Guest' }).Count -eq 1) 'Prod One: Frank (Environment Maker), Bob (System Customizer) and, through the Makers team, Erin and Gina (a guest).'
Assert-That (@($rows1 | Where-Object { $_.Source -eq '5.4' -and $_.Kind -eq 'Application' }).Count -ge 3 -and @($rows1 | Where-Object { $_.Source -eq '5.4' -and $_.Principal -eq 'Old SP' }).Count -eq 0) 'Enabled application users with an admin or build role are handed over; a disabled one is not.'
Assert-That (@($rows1 | Where-Object { $_.Source -eq '6.5' -and $_.Kind -eq 'User' }).Count -eq 1 -and @($rows1 | Where-Object { $_.Source -eq '6.5' -and $_.Kind -eq 'Group' -and $_.PrincipalId -eq $t3 }).Count -eq 1) 'The transcript viewers are one person and one group team.'
Assert-That ($script:AccessSource['6.1'].Read -eq 2 -and $script:AccessSource['3.3'].Read -eq 2 -and $script:AccessSource['5.4'].Read -eq 2 -and $script:AccessSource['6.5'].Read -eq 2) 'Each Dataverse step should record the two environments it read (the third refused).'
Assert-That ($script:EnvFacts[$prod3.Id.ToLower()]['DvAccess'] -eq $false) 'The environment that refused the read is recorded as refused.'
$m1 = Get-PeopleModel
Assert-That ($null -ne $m1 -and @($m1.Rows).Count -eq @($m1.Rows | Select-Object -Property Key, Place, Role, How, Team -Unique).Count) 'The register should have one row for each holder, place, role, way and team.'
$n = $m1.Numbers
Assert-That ($n.People -eq 6 -and $n.TenantWide -eq 2 -and $n.EnvLevel -eq 6 -and $n.Both -eq 2) "People: 6 in all (Alice, Bob, Dave, Frank, Erin, Gina), 2 tenant-wide, 6 in environments, 2 in both (found $($n.People), $($n.TenantWide), $($n.EnvLevel), $($n.Both))."
Assert-That ($n.Guests -eq 1 -and $n.AppUsers -eq 3 -and $n.TeamGroup -eq 3 -and $n.Standing -eq 1 -and $n.Eligible -eq 2 -and $n.Unnamed -eq 1) "One guest, 3 applications (Automation SP, Pipeline SP, Studio SP), 3 teams or groups, 1 standing person, 2 eligible accounts of which 1 has no name (found $($n.Guests), $($n.AppUsers), $($n.TeamGroup), $($n.Standing), $($n.Eligible), $($n.Unnamed))."
Assert-That ($n.Over5 -eq 0 -and $n.Over10 -eq 0 -and $n.EnvironmentsRead -eq 2) 'No environment has more than 5 System Administrators.'
$bobRows = @($m1.Rows | Where-Object { $_.Account -eq 'bob@contoso.test' })
Assert-That (@($bobRows | Select-Object -ExpandProperty Key -Unique).Count -eq 1 -and @($bobRows | Where-Object { $_.How -eq 'PIM eligible' -and $_.Principal -eq 'Bob Builder' }).Count -eq 1) 'Bob is one person across the eligible assignment (named from the owner lookup) and his Dataverse roles.'
Assert-That (@($m1.Rows | Where-Object { $_.PrincipalId -eq $pid1.nobody -and $_.Kind -eq 'Not read' -and $_.Principal -eq 'Name not read' }).Count -eq 1) 'An eligible account that no source names should say so, not carry a guess.'
Assert-That (@($m1.ViewRows | Where-Object { $_.How -eq 'PIM eligible' -and -not $_.Named }).Count -eq 1 -and @($m1.ViewRows).Count -eq @($m1.Rows).Count) 'The page register shows the unnamed eligible accounts as one row for each role.'
Assert-That (@($m1.Top).Count -eq 3 -and $m1.Top[0].Person -eq 'Alice Admin' -and $m1.Top[0].Scopes -eq 3 -and $m1.Top[1].Person -eq 'Bob Builder' -and $m1.Top[1].Scopes -eq 2 -and $m1.Top[2].Person -eq 'Pipeline SP') 'The people with the most access are Alice (tenant, Prod One, Sand Two), Bob (tenant, Prod One) and the Pipeline application (two environments).'
$tr = @($m1.Rows | Where-Object { $_.Principal -eq 'Transcript readers' -and $_.Role -eq 'Bot Transcript Viewer' })
Assert-That ($tr.Count -eq 1 -and $tr[0].Members -eq '6' -and $tr[0].Kind -eq 'Group') 'A team that two checks list once keeps its member count.'
Assert-That (@($m1.Rows | Where-Object { $_.Principal -eq 'Hana Reader' -and $_.Level -eq 'Transcripts' }).Count -eq 1 -and @($m1.Top | Where-Object { $_.Person -eq 'Hana Reader' }).Count -eq 0) 'A transcript viewer is listed in the register but is not a privileged person.'
$ga = @($m1.EntraRoles | Where-Object { $_.Role -eq 'Global Administrator' })[0]; $d365 = @($m1.EntraRoles | Where-Object { $_.Role -eq 'Dynamics 365 Administrator' })[0]
Assert-That ($ga.Standing -eq 1 -and $ga.GroupsAndApplications -eq 2 -and $ga.Eligible -eq 2) 'Global Administrator: one standing person, a group and an application, two eligible accounts.'
Assert-That ($null -eq $d365.Standing -and $null -eq $d365.Eligible) 'A role whose members could not be read says Not read, not 0.'
Assert-That ((Get-Source $m1 'entra').State -eq 'Partly read' -and (Get-Source $m1 'entra').Why -match 'Read for 2 of 3 roles' -and (Get-Source $m1 'entra').Why -match '403') 'The Entra source is Partly read when a role was refused, with the cause.'
Assert-That ((Get-Source $m1 '6.1').State -eq 'Partly read' -and (Get-Source $m1 '6.1').Why -match 'Read in 2 of 3 environments: 1 did not allow the read') 'The Dataverse sources are Partly read when an environment refused, and say how many.'
Assert-That ((Get-Ledger $m1 'People').Value -eq '6+' -and (Get-Ledger $m1 'Over5').Value -eq '0+' -and (Get-Ledger $m1 'Over5').State -eq '') 'A count that is only a floor carries a plus sign, and a source that is not read in full is never called OK.'
Assert-That ($script:Findings.Count -gt 0 -and @($script:Findings | Where-Object { $_.Id -eq '2.1' -and $_.Status -eq 'Pass' }).Count -eq 2) 'The checks should keep raising their own findings.'
$summary = Get-PeopleSummary $m1
Assert-That ($summary.PrivilegedPeople -eq 6 -and $summary.Rows -eq @($m1.Rows).Count -and $summary.Sources['Entra admin roles: standing assignments'] -eq 'Partly read' -and ($summary.Files -contains 'privileged-access.csv')) 'The run summary block should hold the numbers, the source states and the file.'

# ---- 1b: an environment that was not read says Not read in the environment table, never 0 (the model holds null; the page and the Word report print Not read)
$envOf = { param($model, $name) @($model.EnvRows | Where-Object { $_.Environment -eq $name })[0] }
$er1 = & $envOf $m1 'Prod One'; $er2 = & $envOf $m1 'Sand Two'; $er3 = & $envOf $m1 'Prod Three'
Assert-That ($null -ne $er3 -and $null -eq $er3.SystemAdministrators -and $null -eq $er3.OtherAdminOrBuildRoles -and $null -eq $er3.TeamsAndGroups -and $null -eq $er3.ApplicationUsers -and $null -eq $er3.Guests) 'An environment that refused the read says Not read in every column of the environment table (null in the model), never 0.'
Assert-That ($er1.SystemAdministrators -eq 3 -and $er1.OtherAdminOrBuildRoles -eq 4 -and $er1.TeamsAndGroups -eq 2 -and $er1.ApplicationUsers -eq 2 -and $er1.Guests -eq 1) 'An environment that was read keeps its counts.'
Assert-That ($er2.SystemAdministrators -eq 1 -and $er2.OtherAdminOrBuildRoles -eq 0 -and $er2.TeamsAndGroups -eq 0 -and $er2.ApplicationUsers -eq 1 -and $er2.Guests -eq 0) 'An environment that was read and has no such holder says 0, because it was read.'
$pHtml = Get-HtmlPeople ([pscustomobject]@{ People = $m1 })
$envTable = [regex]::Match($pHtml, "id='people-environments'.*?</table>", 'Singleline').Value
$rowHtml = { param($name) [regex]::Match($envTable, "<tr[^>]*><td>$name</td>.*?</tr>", 'Singleline').Value }
Assert-That (@([regex]::Matches((& $rowHtml 'Prod Three'), "<td class='nr' title='[^']+'>Not read</td>")).Count -eq 5 -and @([regex]::Matches((& $rowHtml 'Prod One'), "class='nr'")).Count -eq 0 -and @([regex]::Matches((& $rowHtml 'Sand Two'), "class='nr'")).Count -eq 0) 'The page prints Not read, with the reason, in all five columns of an environment that was not read, and in none of an environment that was read.'
$dx = Get-DocxPartXml { Get-DocxPeople ([pscustomobject]@{ People = $m1 }) }
$w3 = @(Get-DocxRowText $dx '^Prod Three Production '); $w2 = @(Get-DocxRowText $dx '^Sand Two Sandbox ')
Assert-That ($w3.Count -eq 1 -and @([regex]::Matches($w3[0], 'Not read')).Count -eq 5 -and $w2.Count -eq 1 -and $w2[0] -notmatch 'Not read') 'The Word report prints Not read in all five columns of an environment that was not read, and 0 where an environment was read and has no such holder.'

# ---- 1c: an environment that only some steps read says Not read in the columns the others fill, and a floor where two steps fill one column
Initialize-State
foreach ($e in @($prod1, $sand2)) { $script:EnvMap[$e.Id] = $e }
$dvFail['1|access'] = $true; $dvFail['2|appusers'] = $true
$envMap = $script:EnvMap
Test-Dataverse -EnvMap $envMap
Test-DataverseAccess -EnvMap $envMap
Test-DataverseApplicationUser -EnvMap $envMap
$dvFail.Clear()
$mPart = Get-PeopleModel
$pp1 = & $envOf $mPart 'Prod One'; $pp2 = & $envOf $mPart 'Sand Two'
Assert-That ($null -eq $pp1.OtherAdminOrBuildRoles -and $pp1.Guests -eq '0+' -and $pp1.SystemAdministrators -eq 3 -and $pp1.TeamsAndGroups -eq 2 -and $pp1.ApplicationUsers -eq 2) 'Prod One: the maker roles were refused, so Other roles says Not read and Guests is a floor (the System Administrators were read), while the other columns keep their numbers.'
Assert-That ($null -eq $pp2.ApplicationUsers -and $pp2.OtherAdminOrBuildRoles -eq 0 -and $pp2.Guests -eq 0 -and $pp2.SystemAdministrators -eq 1 -and $pp2.TeamsAndGroups -eq 0) 'Sand Two: the application users were refused, so Application users says Not read (not 0) while the other columns keep their numbers.'

# ---- 1d: an environment the Dataverse scan limit left out was read by no step
Initialize-State
foreach ($e in @($prod1, $sand2)) { $script:EnvMap[$e.Id] = $e }
$envMap = $script:EnvMap
$MaxDataverseEnvironments = 1
Test-Dataverse -EnvMap $envMap
Test-DataverseAccess -EnvMap $envMap
Test-DataverseApplicationUser -EnvMap $envMap
$MaxDataverseEnvironments = 0
$mCut = Get-PeopleModel
$cutRows = @($mCut.EnvRows)
$leftOut = @($cutRows | Where-Object { $null -eq $_.SystemAdministrators })
$scanned = @($cutRows | Where-Object { $null -ne $_.SystemAdministrators })
Assert-That ($cutRows.Count -eq 2 -and $leftOut.Count -eq 1 -and $null -eq $leftOut[0].OtherAdminOrBuildRoles -and $null -eq $leftOut[0].TeamsAndGroups -and $null -eq $leftOut[0].ApplicationUsers -and $null -eq $leftOut[0].Guests) 'An environment the Dataverse scan limit left out says Not read in every column.'
Assert-That ($scanned.Count -eq 1 -and $null -ne $scanned[0].OtherAdminOrBuildRoles -and $null -ne $scanned[0].TeamsAndGroups -and $null -ne $scanned[0].ApplicationUsers -and $null -ne $scanned[0].Guests) 'The environment the scan limit let through has numbers in every column.'
Assert-That ((Get-Source $mCut '6.1').Why -match 'Read in 1 of 2 environments: 1 is beyond the scan limit \(-MaxDataverseEnvironments\)\.') 'One environment beyond the scan limit is counted in the reason with the right verb.'

# ---- 2: nothing is claimed that was not read
Initialize-State
Assert-That ($null -eq (Get-PeopleModel)) 'With no source attempted there is no People model and so no page.'
$script:EnvMap = @{ $prod1.Id = $prod1 }
Add-Finding -Id '2.1' -Title 'Global Administrator: active members' -Status Pass
Add-EntraAccess -Role 'Global Administrator' -Active @(@{ principal = @{ '@odata.type' = '#microsoft.graph.user'; id = $pid1.alice; displayName = 'Alice Admin'; userPrincipalName = 'alice@contoso.test' } }) -Eligible $null
$mE = Get-PeopleModel
Assert-That ($null -ne $mE -and (Get-Ledger $mE 'People').Value -eq '1+' -and (Get-Ledger $mE 'Over5').Value -eq 'Not read' -and (Get-Ledger $mE 'Over5').Basis -eq 'System Administrator counts not read' -and (Get-Ledger $mE 'Standing').Value -eq '1') 'With only Entra read, environments say Not read, the people count is a floor (PIM was not read) and the standing assignments, which were read in full, are exact.'
Assert-That ((Get-Source $mE '6.1').State -eq 'Not read' -and (Get-Source $mE '6.1').Why -match 'did not run' -and (Get-Source $mE 'pim').State -eq 'Not read') 'A step that did not run says Not read with the reason.'
Assert-That (@($mE.EnvRows).Count -eq 0 -and $mE.Numbers.Eligible -eq 0 -and -not $mE.Known.Eligible -and (Get-Ledger $mE 'Standing').Basis -match 'not read') 'Eligible accounts that were never read are not shown as 0.'
$SkipDataverse = [switch]$true
$mS = Get-PeopleModel
$SkipDataverse = [switch]$false
Assert-That ((Get-Source $mS '6.1').Why -eq 'Skipped (-SkipDataverse).') 'A skipped step says so.'
Initialize-State
$script:EnvMap = @{ $prod1.Id = $prod1; $sand2.Id = $sand2 }
Add-AccessRow '6.1' $prod1 'Alice Admin' 'alice@contoso.test' 'User' 'System Administrator' 'Direct'
Add-AccessRow '6.1' $prod1 'Bob Builder' 'bob@contoso.test' 'User' 'System Administrator' 'Via team' 'Platform admins'
Add-AccessSource '6.1' -Read 2 -Total 2 -Partial 1
Add-AccessSource '3.3' -Read 2 -Total 2
Add-EnvFact $prod1.Id 'SysAdmins' 2
$mP = Get-PeopleModel
Assert-That ((Get-Source $mP '6.1').State -eq 'Partly read' -and (Get-Source $mP '6.1').Why -match 'Teams could not be read in full in 1 environment' -and (Get-Ledger $mP 'People').Value -eq '2+') 'A team list that was cut makes the source Partly read and the count a floor.'
Assert-That ((Get-Source $mP '5.4').State -eq 'Not read' -and (Get-Ledger $mP 'AppUsers').Value -eq '0+') 'Application users that were never read cannot be called 0: the number is a floor of what was found.'
Add-EnvFact $prod1.Id 'DvAccess' $false
Add-AccessSource '6.1' -Read 1 -Total 2
$mR = Get-PeopleModel
Assert-That ((Get-Source $mR '6.1').Why -match 'Read in 1 of 2 environments: 1 did not allow the read') 'An environment that refused the read is counted in the reason.'

# ---- 3 to 6: the outputs, from hostile data
$root = if ($KeepReportPath) { New-Item -ItemType Directory -Force -Path $KeepReportPath | Select-Object -ExpandProperty FullName } else { Join-Path ([System.IO.Path]::GetTempPath()) ('ppcs-people-' + [guid]::NewGuid().ToString('N')) }
New-Item -ItemType Directory -Force -Path $root | Out-Null
$evil = @{
    Script = '<script>window.__pwn=1</script>'; Img = '<img src=x onerror=window.__pwn=2>'; Close = '</script><script>window.__pwn=3</script>'
    Quote = "x' onmouseover='window.__pwn=4' y='"; DQuote = 'x" onfocus="window.__pwn=5" autofocus="'; Svg = '<svg/onload=window.__pwn=7>'; Style = '</style><style>body{display:none}</style>'
}
$payload = (($evil.Keys | Sort-Object | ForEach-Object { $evil[$_] }) -join ' ')
$emoji = [char]::ConvertFromUtf32(0x1F600)
$names = @{ Person = "Mallory $payload"; Env = "Env $payload"; Team = "Team $payload"; App = "App $payload =cmd|'/C calc'!A0"; Formula = '=HYPERLINK("http://evil.example","x")'; Plus = '+SUM(1+1)'; At = '@SUM(1)' }
function Initialize-ReportState {
    Initialize-State
    foreach ($t in 1, 3, 5, 6, 7, 8, 9, 10, 11, 12, 13, 14, 15, 16, 17, 18) { Add-Finding -Id "$t.1" -Title "Area $t check" -Status Pass }
    $ev1 = New-Env 'e0000000-0000-4000-8000-0000000000a1' $names.Env 'Production'
    $ev2 = New-Env 'e0000000-0000-4000-8000-0000000000a2' $names.Formula 'Sandbox'
    $ev3 = New-Env 'e0000000-0000-4000-8000-0000000000a3' "Plain $emoji env" 'Developer'
    $ev4 = New-Env 'e0000000-0000-4000-8000-0000000000a4' ('Long ' + ('LONGTEXT' * 400)) 'Trial'
    foreach ($e in @($ev1, $ev2, $ev3, $ev4)) { $script:EnvMap[$e.Id] = $e }
    foreach ($e in @($ev1, $ev2, $ev3, $ev4)) { Add-EnvFact $e.Id 'SysAdmins' 2; Set-EnvRead $e '3.3', '5.4' }
    Add-Finding -Id '2.1' -Title 'Global Administrator: active members' -Status Warning -Evidence @([pscustomobject]@{ Role = 'Global Administrator'; User = 'mallory@evil.example'; Environment = $names.Env })
    Add-Finding -Id '2.2' -Title 'Global Administrator: PIM just-in-time usage' -Status Info
    foreach ($id in '6.1', '3.3', '5.4', '6.5') { Add-Finding -Id $id -Title "People check $id" -Status Info }
    $script:OwnerNames['a1111111-1111-4111-8111-000000000009'] = 'Sam Eligible'; $script:OwnerUpns['a1111111-1111-4111-8111-000000000009'] = 'sam.eligible@tenantcorp.test'
    $act = @(
        @{ principal = @{ '@odata.type' = '#microsoft.graph.user'; id = 'a1111111-1111-4111-8111-000000000001'; displayName = $names.Person; userPrincipalName = 'mallory@evil.example' } }
        @{ principal = @{ '@odata.type' = '#microsoft.graph.user'; id = 'a1111111-1111-4111-8111-000000000002'; displayName = 'Ext Partner'; userPrincipalName = 'ext.partner_fabrikam.example#EXT#@tenantcorp.test' } }
        @{ principal = @{ '@odata.type' = '#microsoft.graph.servicePrincipal'; id = 'a3333333-3333-4333-8333-000000000002'; displayName = $names.App; userPrincipalName = $null } }
    )
    Add-EntraAccess -Role 'Global Administrator' -Active $act -Eligible @(@{ principalId = 'a1111111-1111-4111-8111-000000000009' }, @{ principalId = 'a5555555-5555-4555-8555-0000000000ff' })
    foreach ($e in @($ev1, $ev2, $ev3, $ev4)) {
        Add-AccessRow '6.1' $e $names.Person 'mallory@evil.example' 'User' 'System Administrator' 'Direct' '' ''
        Add-AccessRow '6.1' $e $names.Formula '=cmd@evil.example' 'User' 'System Administrator' 'Via team' $names.Team
        Add-AccessRow '3.3' $e $names.Plus '+sum@evil.example' 'User' 'Environment Maker' 'Direct'
        Add-AccessRow '3.3' $e $names.At '@sum@evil.example' 'User' 'System Customizer' 'Direct'
        Add-AccessRow '5.4' $e $names.App '77777777-0000-4000-8000-000000000001' 'Application' 'System Administrator' 'Direct'
        Add-AccessRow '6.5' $e "Viewer $emoji$([char]1)ctrl" 'viewer@evil.example' 'User' 'Bot Transcript Viewer' 'Direct'
    }
    $script:DvTeams[$ev1.Id.ToLower()] = [pscustomobject]@{ EnvId = $ev1.Id; Read = $true; PrivRead = $true; HasMembershipType = $true; Teams = @([pscustomobject]@{ Id = 't0000000-0000-4000-8000-000000000001'; Name = $names.Team; Type = 0; IsDefault = $false; GroupId = ''; Roles = @('System Administrator'); MemberCount = 12; MemberCountCapped = $false }); TeamsCapped = $false; AccessTeams = 0; AccessTeamsCapped = $false; CountsRead = $true; GuestState = 'Read'; GuestTeams = @{}; GuestsCapped = $false; Problems = @() }
    foreach ($id in '6.1', '3.3', '5.4', '6.5') { Add-AccessSource $id -Read 4 -Total 4 }
    $script:Auth.User = 'tester@tenantcorp.test'
    $script:PolicyModel = ConvertTo-PolicyModel -ClassicRows @() -ClassicState 'NotRead' -AcpRows @() -AssignmentRows @() -EnvMap $script:EnvMap -Catalog @{}
    $script:AgentView = @([pscustomobject]@{ Agent = "Agent $payload"; Id = 'c0000000-0000-4000-8000-000000000001'; EnvironmentId = $ev1.Id; Environment = $ev1.Name; Owner = ''; CreatedIn = 'Copilot Studio'; Harness = ''; Orchestration = ''; Auth = 'None'; Channels = 'Direct Line'; LastPublished = '2026-01-01'; Created = '2025-01-01'; ViewerUsers = 1; ViewerGroups = 0; EntireTenant = $false; EditorUsers = 1; EditorGroups = 0; WebSearch = $false; Quarantined = $false; IsManagedSolution = $null; Ops = @(); Model = "gpt-4 $payload"; EntraAgentId = ''; CreatedBy = ''; CapabilityOperations = $null; CapabilityConnectors = $null; ConnectorsReported = $false; ConnectorsListed = 0; ViewersReported = $true; EditorsReported = $true })
}
Initialize-ReportState
$dir = Join-Path $root 'hostile'
New-Item -ItemType Directory -Force -Path $dir | Out-Null
$htmlPath = Write-Report -Dir $dir -Started (Get-Date)
$html = [System.IO.File]::ReadAllText($htmlPath)
$mdl = $script:PeopleModel
Assert-That (@($script:Limitations | Where-Object { $_.Area -in @('Word report', 'PowerPoint deck', 'People and access page') }).Count -eq 0) "No Office or page limitation expected (found: $(@($script:Limitations | ForEach-Object { $_.Area + ': ' + $_.Text }) -join ' | '))."
Assert-That ($null -ne $mdl -and @($mdl.Rows).Count -gt 20) 'The hostile model should hold the register.'
$pageHtml = Get-PageHtml $html 'people'
$envHtml = Get-PageHtml $html 'environments'
$agentHtml = Get-PageHtml $html 'agents'
Assert-That ($pageHtml.Length -gt 3000 -and $envHtml.Length -gt 1000 -and $agentHtml.Length -gt 1000) 'The People, Environments and Agents pages should be in report.html.'
foreach ($k in $evil.Keys) { Assert-That (-not $html.Contains($evil[$k])) "Hostile $k`: the raw payload should not appear in report.html." }
Assert-That ($pageHtml.Contains('&lt;script&gt;window.__pwn=1&lt;/script&gt;')) 'Hostile text should be shown, encoded.'
Assert-That ($html -notmatch '(?i)<script[^>]*>\s*window\.__pwn' -and $html -notmatch '(?i)<img\s' -and $html -notmatch '(?i)<svg/') 'No hostile element should be created.'
$tags = @([regex]::Matches($html, '<[A-Za-z][^>]*>') | ForEach-Object { $_.Value -replace "='[^']*'", "=''" -replace '="[^"]*"', '=""' })
Assert-That (@($tags | Where-Object { $_ -match '(?i)\son[a-z]+\s*=' }).Count -eq 0) 'No tag should carry an event handler attribute.'
Assert-That (@($tags | Where-Object { $_ -match "(?i)(href|src|action)\s*=\s*['""]?\s*(javascript|data|vbscript):" }).Count -eq 0) 'No link should use javascript:, data: or vbscript:.'
Assert-That ($pageHtml -notmatch '[\x00-\x08\x0B\x0C\x0E-\x1F]' -and $pageHtml -notmatch ('LONGTEXT' * 100)) 'No control character should reach the page, and a very long value should be cut.'
Assert-That ($pageHtml -match 'Plain (&#128512;|\uD83D\uDE00) env' -or $pageHtml -match "Viewer (&#128512;|\uD83D\uDE00)") 'Emoji in a name should survive.'
$allIds = @([regex]::Matches($html, " id='([^']+)'") | ForEach-Object { $_.Groups[1].Value })
foreach ($pair in @(@('People', $pageHtml), @('Environments', $envHtml), @('Agents', $agentHtml))) {
    # Tenant text goes in element text only: no tag of these pages may hold an event-handler-like word, not even inside an encoded attribute value.
    $rawTags = @([regex]::Matches($pair[1], '<[A-Za-z][^>]*>') | ForEach-Object { $_.Value })
    Assert-That (@($rawTags | Where-Object { $_ -match '(?i)\son[a-z]+\s*=' }).Count -eq 0) "$($pair[0]) page: no attribute should hold text from the tenant."
    $hrefs = @([regex]::Matches($pair[1], "href='([^']*)'") | ForEach-Object { $_.Groups[1].Value })
    $missing = @($hrefs | Where-Object { $_ -match '^#' } | ForEach-Object { $_.Substring(1) } | Select-Object -Unique | Where-Object { $allIds -notcontains $_ })
    Assert-That ($missing.Count -eq 0) "$($pair[0]) page: every in-page link should point at an element (missing: $($missing -join ', '))."
    Assert-That (@($hrefs | Where-Object { $_ -notmatch '^#' -and $_ -notmatch '^https://(learn\.microsoft\.com|akadrno\.github\.io)/' }).Count -eq 0) "$($pair[0]) page: links should be in-page or to the known hosts only."
}
$inline = @([regex]::Matches($html, '(?is)<script\b[^>]*>(.*?)</script>'))
Assert-That ($inline.Count -eq 2) "report.html should keep exactly two inline scripts (found $($inline.Count))."
$csp = [regex]::Match($html, '<meta http-equiv="Content-Security-Policy" content="([^"]*)">')
Assert-That $csp.Success 'report.html should carry a Content-Security-Policy.'
if ($csp.Success) {
    $sha = [System.Security.Cryptography.SHA256]::Create()
    foreach ($sc in $inline) {
        $norm = $sc.Groups[1].Value.Replace("`r`n", "`n").Replace("`r", "`n")
        $hash = "'sha256-" + [Convert]::ToBase64String($sha.ComputeHash([System.Text.Encoding]::UTF8.GetBytes($norm))) + "'"
        Assert-That $csp.Groups[1].Value.Contains($hash) "The policy should hold the hash of every inline script ($hash)."
    }
    $sha.Dispose()
    Assert-That ($csp.Groups[1].Value -notmatch 'unsafe-eval|script-src[^;]*unsafe-inline' -and ([regex]::Matches($csp.Groups[1].Value, "'sha256-")).Count -eq 2) 'The policy should allow only the two scripts by hash.'
}
Assert-That ($inline[1].Groups[1].Value -match "getElementById\('people-register'\)") 'The filter script should be part of the report script, so the hash covers it.'
$js = Get-PeopleScript
Assert-That ($js -notmatch 'innerHTML|outerHTML|insertAdjacentHTML|document\.write|eval\(|new Function|setTimeout\(["'']|setInterval\(["'']|location\.href\s*=|\.open\(') 'The filter script must not build HTML from data or run strings as code.'
Assert-That ($js -notmatch 'querySelector\([^)]*(hash|value)') 'Field values must never be used to build a selector.'
$node = Get-Command node -ErrorAction SilentlyContinue
if ($node) {
    $tmpJs = Join-Path $root 'page.js'
    [System.IO.File]::WriteAllText($tmpJs, $inline[1].Groups[1].Value, (New-Object System.Text.UTF8Encoding($false)))
    $out = & node --check $tmpJs 2>&1
    Assert-That ($LASTEXITCODE -eq 0) "The report script should have valid syntax (node said: $($out | Select-Object -First 2))."
}
# 4: it reads without JavaScript
Assert-That ($pageHtml -match "<table class='data sortable ' *>|<table class='data sortable '>" -and $pageHtml -match "id='people-register'") 'The register is a real table, so the page reads without JavaScript.'
Assert-That ($pageHtml -match "<div class='filters jsonly'" -and $html -match 'html:not\(\.js\) \.jsonly\{display:none\}') 'The filter buttons need JavaScript and are hidden without it.'
Assert-That ($html -match '\.skip,nav\.pager,\.jsonly,\.tools,[^{]*\.filters[^{]*\{display:none!important\}') 'Printing should hide the filter bar.'
$regRows = @([regex]::Matches($pageHtml, "<tr data-kind='[^']*' data-where='[^']*' data-how='[^']*'>"))
Assert-That ($regRows.Count -eq [Math]::Min(@($mdl.ViewRows).Count, $script:PeopleHtmlRows)) "Every register row should carry the three data attributes the filters read ($($regRows.Count) of $(@($mdl.ViewRows).Count))."
Assert-That ($pageHtml -notmatch "data-(kind|where|how)='[^']*[<>&\s][^']*'" -or @([regex]::Matches($pageHtml, "data-(kind|where|how)='([^']*)'") | Where-Object { $_.Groups[2].Value -notin @('User', 'Guest', 'Application', 'Team', 'Group', 'Not read', 'Other', 'tenant', 'prod', 'other', 'Direct', 'Via team', 'PIM eligible') }).Count -eq 0) 'The data attributes should hold fixed words only, never text from the tenant.'
Assert-That ($pageHtml -match "id='people-top'" -and $pageHtml -match "id='people-entra'" -and $pageHtml -match "id='people-environments'" -and $pageHtml -match 'How to read this page' -and $pageHtml -match 'What this page read') 'The page has its ledger, registers, how-to-read note and sources.'
Assert-That ($pageHtml -match "class='ledger'" -and ([regex]::Matches($pageHtml, "class='lgrow'")).Count -eq 6) 'The ledger has six rows.'
# CSV
$csvPath = Join-Path $dir 'privileged-access.csv'
Assert-That (Test-Path -LiteralPath $csvPath) 'privileged-access.csv should be written.'
$pc = Read-CsvCells $csvPath
Assert-That ($pc.Rows.Count -eq @($mdl.Rows).Count) "privileged-access.csv should hold every row of the model (found $($pc.Rows.Count) of $(@($mdl.Rows).Count))."
Assert-That ((@($pc.Rows[0].PSObject.Properties.Name) -join ',') -eq 'Principal,Kind,Where,Role,How,Team,Members,SourceCheck,Account,PrincipalId,EnvironmentType,EnvironmentId') 'privileged-access.csv should have its documented columns.'
Assert-That (@($pc.Cells | Where-Object { $_ -match '^[=+\-@\t\r]' -and $_ -notmatch '^-?\d+(\.\d+)?$' }).Count -eq 0) 'No CSV cell may start a formula.'
Assert-That (@($pc.Cells | Where-Object { $_ -match '[\x00-\x08\x0B\x0C\x0E-\x1F]' }).Count -eq 0) 'No control character may be written to the CSV file.'
Assert-That (@($pc.Rows | Where-Object { $_.Principal -like "*window.__pwn=1*" }).Count -gt 0) 'Hostile text is written as text in the CSV file (neutralized, not dropped).'
Assert-That (@($pc.Rows | Where-Object { $_.Kind -eq 'Not read' -and $_.Principal -eq 'Name not read' -and $_.PrincipalId -eq 'a5555555-5555-4555-8555-0000000000ff' }).Count -eq 1 -and @($pc.Rows | Where-Object { $_.Principal -eq 'Sam Eligible' -and $_.How -eq 'PIM eligible' }).Count -eq 1) 'The CSV keeps every eligible account, named from the owner lookup where it is known.'
# 5: the numbers agree
$docxXml = Get-OfficeXml (Join-Path $dir 'report.docx')
$pptxXml = Get-OfficeXml (Join-Path $dir 'report.pptx')
$peopleValue = (Get-Ledger $mdl 'People').Value
Assert-That ($pageHtml -match ("<dt>People with privileged access</dt><dd class='v'>$([regex]::Escape($peopleValue))</dd>")) "The page should show $peopleValue people."
Assert-That ($docxXml -match 'People and access' -and $docxXml -match 'Who holds what' -and $docxXml -match 'Tenant-wide Entra admin roles' -and $docxXml -match 'privileged-access\.csv') 'The Word report should have the People and access section.'
Assert-That ($docxXml -match ('>' + [regex]::Escape($peopleValue) + '<')) 'The Word report should show the same people count as the page.'
Assert-That ($pptxXml -match 'People and access' -and $pptxXml -match 'People with privileged access' -and $pptxXml -match ('>' + [regex]::Escape($peopleValue) + '<')) 'The deck should have the People and access slide with the same people count.'
$sj = Get-Content -LiteralPath (Join-Path $dir 'run-summary.json') -Raw | ConvertFrom-Json
Assert-That ($sj.People.PrivilegedPeople -eq $mdl.Numbers.People -and $sj.People.Rows -eq $pc.Rows.Count -and $sj.ReportFiles -contains 'report.docx') 'run-summary.json should hold the same numbers.'
Assert-That ($sj.People.Files -contains 'privileged-access.csv') 'run-summary.json should name the file.'
foreach ($k in $evil.Keys) { Assert-That (-not $docxXml.Contains($evil[$k]) -and -not $pptxXml.Contains($evil[$k])) "Hostile $k`: the raw payload should not appear in the Office files." }
Assert-That ($docxXml -notmatch '(?i)Target="https://[^"]*evil' -and $pptxXml -notmatch '(?i)Target="https://[^"]*evil') 'An address from the tenant should never become a link in an Office file.'
Assert-That ($docxXml -notmatch '(?i)instrText[^>]*>[^<]*(cmd|calc)') 'Tenant text should never become a field instruction.'
Assert-That ($docxXml -notmatch ('LONGTEXT' * 100) -and $pptxXml -notmatch ('LONGTEXT' * 100)) 'A very long value should be cut in the Office files.'
$sizes = @([regex]::Matches($pptxXml, 'sz="(\d+)"') | ForEach-Object { [int]$_.Groups[1].Value })
Assert-That (@($sizes | Where-Object { $_ -lt 1000 }).Count -eq 0) 'Text on slides should be at least 10 pt.'
# -Format is honored: the CSV file is written without the HTML report
$dirF = Join-Path $root 'format'
New-Item -ItemType Directory -Force -Path $dirF | Out-Null
$Format = @('Docx')
[void](Write-Report -Dir $dirF -Started (Get-Date))
$Format = @('All')
Assert-That ((Test-Path (Join-Path $dirF 'report.docx')) -and -not (Test-Path (Join-Path $dirF 'report.html')) -and -not (Test-Path (Join-Path $dirF 'report.pptx')) -and (Test-Path (Join-Path $dirF 'privileged-access.csv'))) '-Format Docx should write the Word report and the CSV file, not the HTML or the deck.'
Initialize-ReportState
$Format = @('Html')
$dirH = Join-Path $root 'htmlonly'
New-Item -ItemType Directory -Force -Path $dirH | Out-Null
$htmlOnly = [System.IO.File]::ReadAllText((Write-Report -Dir $dirH -Started (Get-Date)))
$Format = @('All')
Assert-That ((Test-Path (Join-Path $dirH 'privileged-access.csv')) -and -not (Test-Path (Join-Path $dirH 'report.docx')) -and $htmlOnly.Contains("id='people'")) '-Format Html should still write the CSV file.'

# 6: -Redact
Initialize-ReportState
$script:Redaction.Active = $true
try {
    $dirR = Join-Path $root 'redacted'
    New-Item -ItemType Directory -Force -Path $dirR | Out-Null
    [void](Write-Report -Dir $dirR -Started (Get-Date))
    $files = @(Get-ChildItem -LiteralPath $dirR -Recurse -File)
    $texts = @{}
    foreach ($f in $files) {
        if ($f.Extension -in @('.docx', '.pptx')) { $texts[$f.Name] = (Get-OfficeScanText -Path $f.FullName) }
        elseif ($f.Extension -in @('.html', '.csv', '.json')) { $texts[$f.Name] = [System.IO.File]::ReadAllText($f.FullName) }
    }
    $raw = @('mallory@evil.example', 'ext.partner_fabrikam.example', 'sam.eligible@tenantcorp.test', 'Sam Eligible', 'Ext Partner', '77777777-0000-4000-8000-000000000001', 'a1111111-1111-4111-8111-000000000001', ('Plain ' + $emoji + ' env'), 'viewer@evil.example', 'sum@evil.example', 'cmd@evil.example', $names.Person.Substring(0, 30), $names.Env.Substring(0, 30), $names.Team.Substring(0, 30), $names.App.Substring(0, 30))
    foreach ($name in $texts.Keys) {
        $t = $texts[$name]
        $t2 = if ($name -like '*.html') { Convert-HtmlText -Html $t -Scan } else { $t }
        foreach ($needle in $raw) { Assert-That (-not $t2.Contains($needle)) "Redacted $name`: '$needle' should not appear." }
    }
    Assert-That ($texts.ContainsKey('privileged-access.csv') -and $texts['privileged-access.csv'] -match 'User \d{3}' -and $texts['privileged-access.csv'] -match 'Environment \d{3}') 'The redacted CSV file should hold pseudonyms.'
    Assert-That ($texts['report.html'] -match 'Environment \d{3}' -and $texts['report.docx'] -match 'User \d{3}' -and $texts['report.pptx'] -match 'People and access') 'Redacted outputs should hold pseudonyms.'
    $check = Test-RedactionOutput -Dir $dirR
    Assert-That ($check.Count -eq 0) "The post-write redaction check should find nothing (found $($check.Count) in $(@($check.Survivors | ForEach-Object { $_.File }) -join ', '))."
    $planted = Join-Path $dirR 'privileged-access.csv'
    [System.IO.File]::AppendAllText($planted, "`n""$($names.Person)"",""User"",""x"",""x"",""x"",""x"",""x"",""x"",""x"",""x"",""x"",""x""", (New-Object System.Text.UTF8Encoding($true)))
    $check2 = Test-RedactionOutput -Dir $dirR
    Assert-That ($check2.Count -gt 0 -and (@($check2.Survivors | ForEach-Object { $_.File }) -contains 'privileged-access.csv')) 'The post-write redaction check should read the new CSV file.'
}
finally { $script:Redaction.Active = $false }

# ---- 7: Agents and Environments
$oldAgent = @('Agent', 'Environment', 'Owner', 'Authentication', 'Channels', 'Published', 'RiskScore', 'Rating', 'Signals', 'Credits30d', 'OwnerId', 'AgentId', 'EnvironmentId')
$oldEnv = @('Environment', 'Type', 'Managed', 'Group', 'SecurityGroup', 'Geo', 'Retention', 'State', 'Apps', 'Flows', 'Agents', 'Sites', 'ConversationAudit', 'DataverseAudit', 'SystemAdmins', 'RiskScore', 'Rating', 'Flags', 'EnvironmentId')
Assert-That ((@($AgentRiskColumns | Select-Object -First $oldAgent.Count) -join ',') -eq ($oldAgent -join ',') -and (@($AgentRiskColumns | Select-Object -Skip $oldAgent.Count) -join ',') -eq 'CreatedIn,Harness,Orchestration,Model,EntraAgentIdentity,Creator,Editors,Viewers,ToolOperations,Connectors') 'The agent register columns are appended, in order, and the existing ones are unchanged.'
Assert-That ((@($EnvProfileColumns | Select-Object -First $oldEnv.Count) -join ',') -eq ($oldEnv -join ',') -and (@($EnvProfileColumns | Select-Object -Skip $oldEnv.Count) -join ',') -eq 'Creator,Created,LastModified,Description,ReleaseChannel,KeyManagement,EarliestBackup,SecurityGroupName,CreditsAllocated') 'The environment profile columns are appended, in order, and the existing ones are unchanged.'
# the inventory fields are read, and a missing one is Not reported
Initialize-State
$e7 = New-Env 'e0000000-0000-4000-8000-0000000000b1' 'Agent Home' 'Production'
$script:EnvMap[$e7.Id] = $e7
$script:OwnerNames['a1111111-1111-4111-8111-0000000000c1'] = 'Cora Creator'
function New-InventoryAgent {
    param([string]$N, [hashtable]$Props)
    $p = [ordered]@{ displayName = "Agent $N"; environmentId = $e7.Id; ownerId = 'a1111111-1111-4111-8111-0000000000c1'; authentication = 'None'; channels = @('Direct Line'); lastPublishedAt = '2026-01-01T00:00:00Z'; createdAt = '2025-01-01T00:00:00Z' }
    foreach ($k in $Props.Keys) { $p[$k] = $Props[$k] }
    [pscustomobject]@{ name = ('c0000000-0000-4000-8000-{0:D12}' -f [int]$N); properties = [pscustomobject]$p }
}
$fullAgent = New-InventoryAgent 1 @{ createdIn = 'Copilot Studio'; harness = 'Standard'; orchestration = 'Generative'; model = 'gpt-4.1'; entraAgentId = 'd0000000-0000-4000-8000-000000000001'; createdBy = 'a1111111-1111-4111-8111-0000000000c1'
    sharedWithViewers = [pscustomobject]@{ userCount = 3; groupCount = 1; entireTenant = $false }; sharedWithEditors = [pscustomobject]@{ userCount = 2; groupCount = 0 }
    capabilitiesCounts = [pscustomobject]@{ distinctPowerPlatformConnectors = 7; distinctPowerPlatformConnectorsOperations = 41 }
    powerPlatformConnectors = @([pscustomobject]@{ connectorId = 'shared_office365'; operations = @([pscustomobject]@{ operationId = 'SendEmailV2'; usedAs = 'Tool'; connectionProvider = 'Maker' }) }) }
$sparse = New-InventoryAgent 2 @{}
$listed = New-InventoryAgent 3 @{ createdIn = 'Copilot Studio'; model = 'gpt-4.1'; sharedWithViewers = [pscustomobject]@{ userCount = 0; groupCount = 0; entireTenant = $true }
    powerPlatformConnectors = @([pscustomobject]@{ connectorId = 'shared_a'; operations = @([pscustomobject]@{ operationId = 'Get' }, [pscustomobject]@{ operationId = 'Put' }) }, [pscustomobject]@{ connectorId = 'shared_b'; operations = @() }) }
$script:AgentView = @(Test-Agents -Inv @{ Agents = (New-Result @($fullAgent, $sparse, $listed)) } -EnvMap $script:EnvMap)
$av = @($script:AgentView)
Assert-That ($av.Count -eq 3 -and $av[0].Model -eq 'gpt-4.1' -and $av[0].EntraAgentId -and $av[1].Model -eq '' -and -not $av[1].ConnectorsReported -and -not $av[1].ViewersReported -and $av[0].ViewersReported) 'Test-Agents reads the fields the inventory documents and records whether each was reported.'
Assert-That ($script:Kpi['Agents with an Entra Agent ID'] -eq 1 -and $script:Kpi['Agents'] -eq 3) 'The Entra Agent ID KPI counts the agents that have one.'
$reg = @(Get-AgentRiskRegister)
$rf = @($reg | Where-Object { $_.Agent -eq 'Agent 1' })[0]; $rs = @($reg | Where-Object { $_.Agent -eq 'Agent 2' })[0]; $rl = @($reg | Where-Object { $_.Agent -eq 'Agent 3' })[0]
Assert-That ($rf.CreatedIn -eq 'Copilot Studio' -and $rf.Harness -eq 'Standard' -and $rf.Orchestration -eq 'Generative' -and $rf.Model -eq 'gpt-4.1' -and $rf.EntraAgentIdentity -eq 'Yes' -and $rf.Creator -eq 'Cora Creator') 'A fully reported agent shows what the inventory returned, and the creator by name.'
Assert-That ($rf.Editors -eq '2 users, 0 groups' -and $rf.Viewers -eq '3 users, 1 group' -and $rf.ToolOperations -eq 41 -and $rf.Connectors -eq 7) 'Sharing is counted from the inventory, and the capability totals win over the listed items.'
Assert-That ($rs.CreatedIn -eq 'Not reported' -and $rs.Harness -eq 'Not reported' -and $rs.Orchestration -eq 'Not reported' -and $rs.Model -eq 'Not reported' -and $rs.EntraAgentIdentity -eq 'Not reported' -and $rs.Creator -eq 'Not reported' -and $rs.Editors -eq 'Not reported' -and $rs.Viewers -eq 'Not reported' -and $rs.ToolOperations -eq 'Not reported' -and $rs.Connectors -eq 'Not reported') 'An agent whose record lacks the fields says Not reported everywhere (the Entra Agent ID too, which is a preview field), and never 0, No or a guess.'
Assert-That ($rl.Viewers -eq 'Entire tenant' -and $rl.Connectors -eq 2 -and $rl.ToolOperations -eq 2 -and $rl.Editors -eq 'Not reported') 'Without capability totals the items the record lists are counted; a missing sharing block is Not reported.'
# the score does not change when the new fields are removed
$stripped = @($av | ForEach-Object { $c = $_.PSObject.Copy(); foreach ($p in 'Model', 'EntraAgentId', 'CreatedBy', 'CapabilityOperations', 'CapabilityConnectors', 'ConnectorsReported', 'ConnectorsListed', 'ViewersReported', 'EditorsReported') { $c.PSObject.Properties.Remove($p) }; $c })
$script:AgentView = $stripped
$regOld = @(Get-AgentRiskRegister)
$script:AgentView = $av
Assert-That ((@($reg | Sort-Object Agent | ForEach-Object { "$($_.Agent)|$($_.RiskScore)|$($_.Rating)|$($_.Signals)" }) -join "`n") -eq (@($regOld | Sort-Object Agent | ForEach-Object { "$($_.Agent)|$($_.RiskScore)|$($_.Rating)|$($_.Signals)" }) -join "`n")) 'The risk score, rating and signals do not depend on the new fields.'
Assert-That ((Get-AgentModelText $reg) -eq 'gpt-4.1: 2; Not reported: 1') 'The agents are counted by model as text, with Not reported for an agent with no model.'
# environments: the BAP read, the environment management read and the inventory
Initialize-State
$envA = New-Env 'e0000000-0000-4000-8000-0000000000c1' 'Env Alpha' 'Production' $true $true 'b2222222-2222-4222-8222-000000000001' 'orgA'
$script:EnvMap[$envA.Id] = $envA
$bapEnv = [pscustomobject]@{ name = $envA.Id; properties = [pscustomobject]@{
        description = "Line one`r`nline two $payload"; createdBy = [pscustomobject]@{ id = 'a1111111-1111-4111-8111-0000000000c1'; displayName = 'Bap Creator' }; createdTime = '2024-03-01T10:00:00Z'; lastModifiedTime = '2026-11-20T09:30:00Z'
        updateCadence = [pscustomobject]@{ id = 'Frequent' }; protectionStatus = [pscustomobject]@{ keyManagedBy = 'Customer' }; retentionDetails = [pscustomobject]@{ backupsAvailableFromDateTime = '2026-11-01T00:00:00Z' } } }
Add-BapEnvironmentFact $bapEnv
Add-BapEnvironmentFact ([pscustomobject]@{ name = 'e0000000-0000-4000-8000-0000000000c2'; properties = [pscustomobject]@{ displayName = 'Empty' } })
$fa = $script:EnvFacts[$envA.Id.ToLower()]
Assert-That ($fa['CreatorName'] -eq 'Bap Creator' -and $fa['ReleaseChannel'] -eq 'Frequent' -and $fa['KeyManagedBy'] -eq 'Customer' -and $fa.ContainsKey('BapBackupsFrom') -and $fa['BapRead'] -eq $true) 'The BAP environment read stores the creator, release channel, key management and earliest backup.'
$fe = $script:EnvFacts['e0000000-0000-4000-8000-0000000000c2']
Assert-That ($fe['BapRead'] -eq $true -and -not $fe.ContainsKey('Description') -and -not $fe.ContainsKey('CreatorName') -and -not $fe.ContainsKey('ReleaseChannel')) 'A field the BAP read did not return is not stored, so it can only be Not read.'
$mm = Merge-Environments @{ Envs = (New-Result @([pscustomobject]@{ name = $envA.Id; location = 'unitedstates'; properties = [pscustomobject]@{ displayName = 'Env Alpha'; environmentType = 'Production'; createdBy = 'a1111111-1111-4111-8111-0000000000c1'; createdAt = '2024-03-01T00:00:00Z' } })); EnvMgmt = (New-Result @([pscustomobject]@{ id = $envA.Id; displayName = 'Env Alpha'; type = 'Production'; url = 'https://orgA.crm.dynamics.com'; dataverseId = 'dv-A'; securityGroupId = 'b2222222-2222-4222-8222-000000000001'; retentionDetails = [pscustomobject]@{ retentionPeriod = 'P7D'; availableFromDateTime = '2026-10-01T00:00:00Z' } })); BapEnvs = $null }
$fm = $script:EnvFacts[$envA.Id.ToLower()]
Assert-That ($fm['BackupsFrom'] -eq '2026-10-01T00:00:00Z' -and $fm['CreatedByInventory'] -eq 'a1111111-1111-4111-8111-0000000000c1') 'Merge-Environments keeps the earliest backup and the creator the services returned.'
$script:EnvMap = $mm
$script:DvTeams[$envA.Id.ToLower()] = [pscustomobject]@{ Teams = @([pscustomobject]@{ Id = 't1'; Name = 'Power Platform Users'; Type = 2; GroupId = 'B2222222-2222-4222-8222-000000000001' }, [pscustomobject]@{ Id = 't2'; Name = 'Not a group'; Type = 0; GroupId = '' }) }
$script:OwnerNames['a1111111-1111-4111-8111-0000000000c1'] = 'Cora Creator'
$ep = @(Get-EnvironmentProfile)[0]
Assert-That ($ep.Creator -eq 'Cora Creator' -and $ep.Created -eq '2024-03-01 00:00 UTC' -and $ep.LastModified -eq '2026-11-20 09:30 UTC' -and $ep.ReleaseChannel -eq 'Frequent' -and $ep.KeyManagement -eq 'Customer-managed' -and $ep.EarliestBackup -eq '2026-10-01 00:00 UTC') 'The profile shows the creator by name, the dates, the release channel, key management and the earliest backup.'
Assert-That ($ep.SecurityGroupName -eq 'Power Platform Users' -and $ep.CreditsAllocated -eq 'Not read') 'The security group name comes from a Dataverse team of that group, and capacity that was not read says Not read.'
Assert-That ($ep.Description -notmatch "[\r\n]" -and $ep.Description -match '^Line one line two' -and $ep.Description.Length -le 300) 'The description is one clean line and is cut.'
$script:Redaction.Active = $true
$epR = @(Get-EnvironmentProfile)[0]
$script:Redaction.Active = $false
Assert-That ($epR.Description -eq 'Hidden by -Redact') 'A run with -Redact does not carry the free-text description.'
$script:DvTeams.Clear(); $script:EnvFacts.Clear()
$e0 = @(Get-EnvironmentProfile)[0]
Assert-That ($e0.Creator -eq 'Cora Creator' -or $e0.Creator -eq 'Not read') 'Without facts the creator is the ID the service returned or Not read.'
Assert-That ($e0.Created -eq '2024-03-01 00:00 UTC' -and $e0.LastModified -eq 'Not read' -and $e0.Description -eq 'Not read' -and $e0.ReleaseChannel -eq 'Not read' -and $e0.KeyManagement -eq 'Not read' -and $e0.EarliestBackup -eq 'Not read' -and $e0.SecurityGroupName -eq 'Not read') 'Every value no read returned is Not read, and key management is never assumed to be Microsoft-managed.'
$mm[$envA.Id].Cmk = $true
Assert-That ((@(Get-EnvironmentProfile)[0]).KeyManagement -eq 'Customer-managed') 'A customer-managed key that the environment management read reported shows even without the BAP read.'
$mm[$envA.Id].SecurityGroupId = ''
Assert-That ((@(Get-EnvironmentProfile)[0]).SecurityGroupName -eq 'No security group') 'An environment with Dataverse and no security group says so.'

# the pages: separate columns, links to the Data policies row and to the findings
Initialize-ReportState
$script:EnvFacts.Clear()
foreach ($e in @($script:EnvMap.Values)) { Add-EnvFact $e.Id 'ConvAudit' $true; Add-EnvFact $e.Id 'DvAudit' $false; Add-EnvFact $e.Id 'SysAdmins' 3 }
$script:Findings.Add([pscustomobject]@{ Key = 'F900'; Id = '9.9'; Title = 'Needs a look'; Status = 'Fail'; Evidence = @([pscustomobject]@{ Environment = $names.Env }) }) | Out-Null
$dirE = Join-Path $root 'envpage'
New-Item -ItemType Directory -Force -Path $dirE | Out-Null
$htmlE = [System.IO.File]::ReadAllText((Write-Report -Dir $dirE -Started (Get-Date)))
$envPage = Get-PageHtml $htmlE 'environments'
Assert-That ($envPage -match "id='environments-register'" -and $envPage -match "id='environments-assets'" -and $envPage -match "id='environments-details'") 'The Environments page keeps its register and adds what each environment holds and audits, and how it was created and is kept.'
foreach ($h in 'Apps', 'Flows', 'Agents', 'Sites', 'Conversation audit', 'Dataverse audit', 'Related') { Assert-That ($envPage -match "<th scope='col'[^>]*>$h</th>") "The Environments register should have a $h column." }
Assert-That ($envPage -notmatch "<th scope='col'[^>]*>Assets</th>" -and $envPage -notmatch "<th scope='col'[^>]*>Audit</th>" -and $envPage -notmatch '\d+&nbsp;/&nbsp;\d+|\d+\u00a0/\u00a0\d+') 'The composite Assets and Audit cells are gone.'
Assert-That ($envPage -match "<a href='#polenv-\d+'>Data policies</a>") 'Each environment links to its Data policies row.'
$polIds = @([regex]::Matches($htmlE, "<tr id='(polenv-\d+)'") | ForEach-Object { $_.Groups[1].Value })
$polLinks = @([regex]::Matches($envPage, "href='#(polenv-\d+)'") | ForEach-Object { $_.Groups[1].Value } | Select-Object -Unique)
Assert-That ($polLinks.Count -gt 0 -and @($polLinks | Where-Object { $polIds -notcontains $_ }).Count -eq 0) 'Every Data policies link points at a row of that page.'
Assert-That ($envPage -match "<a href='#f-F900'>9\.9<span class='sr'> Needs a look</span></a>") 'An environment links to the open findings whose evidence names it, by check number with the title read aloud.'
# The cell on its own, with an environment that only these findings name.
$relFindings = @(@('F910', '9.9', 'Needs a look', 'Fail'), @('F911', '9.9', 'Same check, another finding', 'Warning'), @('F912', '9.8', 'Second check', 'Warning'), @('F913', '9.7', 'Third check', 'Warning'), @('F914', '9.6', 'Fourth check', 'Warning'))
foreach ($extra in $relFindings) {
    $script:Findings.Add([pscustomobject]@{ Key = $extra[0]; Id = $extra[1]; Title = $extra[2]; Status = $extra[3]; Evidence = @([pscustomobject]@{ Environment = 'Related test environment' }) }) | Out-Null
}
$relCell = [string](Get-EnvironmentRelatedLink ([pscustomobject]@{ Policies = $null; EnvProfile = @([pscustomobject]@{ EnvironmentId = 'E1'; Environment = 'Related test environment' }) }))['e1']
Assert-That ($relCell -match "^Checks <a href='#f-F910'>9\.9<span class='sr'> Needs a look</span></a>, <a href='#f-F912'>9\.8<span class='sr'> Second check</span></a>, <a href='#f-F913'>9\.7" -and $relCell -match 'and 1 more' -and $relCell -notmatch 'F911|F914') 'The Related column links each check number once, three at most, and counts the rest.'
foreach ($extra in $relFindings) { $script:Findings.Remove(@($script:Findings | Where-Object { $_.Key -eq $extra[0] })[0]) | Out-Null }
Assert-That ($envPage -match "<th scope='col'[^>]*>Copilot credits allocated</th>" -and $envPage -match "<td class='nr' title='[^']*'>Not read</td>") 'Capacity that was not read, and every other value no read returned, says Not read.'
$agentPage = Get-PageHtml $htmlE 'agents'
Assert-That ($agentPage -match "id='agents-register'" -and $agentPage -match "id='agents-build'" -and $agentPage -match 'Agents by model' -and $agentPage -match 'Entra Agent ID') 'The Agents page keeps its register and adds how each agent is built and shared.'
$er = Read-CsvCells (Join-Path $dirE 'environment-profile.csv'); $ar = Read-CsvCells (Join-Path $dirE 'agent-risk-register.csv')
Assert-That (@($er.Rows[0].PSObject.Properties.Name).Count -eq $EnvProfileColumns.Count -and @($ar.Rows[0].PSObject.Properties.Name).Count -eq $AgentRiskColumns.Count) 'The CSV files carry the appended columns.'
Assert-That (@($ar.Rows).Count -ge 1 -and @($ar.Rows | Where-Object { $_.EntraAgentIdentity -ne 'Not reported' }).Count -eq 0) 'The CSV file says Not reported, not No, for an agent that did not report an Entra Agent ID.'
Assert-That (@($er.Cells | Where-Object { $_ -match '^[=+\-@\t\r]' -and $_ -notmatch '^-?\d+(\.\d+)?$' }).Count -eq 0 -and @($ar.Cells | Where-Object { $_ -match '^[=+\-@\t\r]' -and $_ -notmatch '^-?\d+(\.\d+)?$' }).Count -eq 0) 'No new CSV cell may start a formula.'
$docxE = Get-OfficeXml (Join-Path $dirE 'report.docx'); $pptxE = Get-OfficeXml (Join-Path $dirE 'report.pptx')
Assert-That ($docxE -match 'How the agents are built and shared' -and $docxE -match 'Who created each environment and how it is kept' -and $pptxE -match 'Agents by model' -and $pptxE -match 'Key management') 'The Word report and the deck carry the Agents and Environments additions.'

# ---- 9: long team lists, tables that are cut, an Entra Agent ID that was not reported, and counts of one
# 9a: a team list is as long as a maker makes it. The member counts are found without scanning the list for every team, and the rows are the ones the scan made.
function Get-AccessTeamRowReference {
    # The algorithm as it was before the speed-up: the member count of every team is looked up in the whole list, before its roles are looked at.
    $out = New-Object System.Collections.ArrayList
    foreach ($k in @($script:DvTeams.Keys | Sort-Object)) {
        $snap = $script:DvTeams[$k]
        if (-not $snap.PrivRead) { continue }
        $env = $script:EnvMap[$k]
        if (-not $env) { $env = [pscustomobject]@{ Id = $k; Name = $k; Type = '' } }
        foreach ($t in @($snap.Teams | Sort-Object Name, Id)) {
            $members = Get-TeamMemberText $snap $t.Id
            foreach ($role in @($t.Roles | Sort-Object)) {
                if (-not (Get-AccessLevel $role)) { continue }
                $kind = 'Team'
                if ($t.Type -eq 2 -or $t.Type -eq 3) { $kind = 'Group' }
                [void]$out.Add((Get-AccessRowObject -Source '6.2' -Env $env -Principal ([string]$t.Name) -Account '' -Kind $kind -Role ([string]$role) -How 'Direct' -Team '' -PrincipalId ([string]$t.Id) -Members $members))
            }
        }
    }
    return @($out)
}
function New-TeamObject {
    param([string]$Id, [string]$Name, [int]$Type, [string[]]$Roles, $Count, [bool]$Capped)
    [pscustomobject]@{ Id = $Id; Name = $Name; Type = $Type; IsDefault = $false; GroupId = ''; Roles = $Roles; MemberCount = $Count; MemberCountCapped = $Capped }
}
# Teams of every shape the rows depend on, or a plain list in which one team in $RoleEvery holds a role this page follows.
function Add-TeamSnapshot {
    param([int]$EnvNo, [int]$TeamCount, [int]$RoleEvery = 1, [switch]$Mixed)
    $eid = ('e0000000-0000-4000-8000-{0:D12}' -f (5000 + $EnvNo))
    $script:EnvMap[$eid] = [pscustomobject]@{ Id = $eid; Name = "Team Env $EnvNo"; Type = $(if ($EnvNo % 3 -eq 0) { 'Sandbox' } else { 'Production' }) }
    $list = New-Object System.Collections.ArrayList
    for ($i = 1; $i -le $TeamCount; $i++) {
        $tid = ('{0:x8}-0000-4000-8000-{1:D12}' -f $EnvNo, $i)
        if ($Mixed) {
            # followed and unfollowed roles, roles out of order, no roles, groups, a count that was not read, a count that was cut, an upper-case ID
            $roles = switch ($i % 7) { 0 { @('System Administrator', 'Basic User', 'Bot Transcript Viewer') } 1 { @('Environment Maker') } 2 { @('Basic User') } 3 { @() } 4 { @('System Customizer', 'Environment Maker') } 5 { @('Bot Contributor') } default { @('Delegate', 'System Administrator') } }
            $count = $(if ($i % 11 -eq 0) { $null } else { $i * 3 })
            $id2 = $(if ($i % 13 -eq 0) { $tid.ToUpper() } else { $tid })
            [void]$list.Add((New-TeamObject $id2 "Team $(if ($i % 5 -eq 0) { 'b' } else { 'a' }) $i" ($i % 4) $roles $count ($i % 17 -eq 0)))
        }
        else {
            [void]$list.Add((New-TeamObject $tid "Team $i" 0 $(if ($i % $RoleEvery -eq 0) { @('Environment Maker') } else { @('Basic User') }) $i ($i % 97 -eq 0)))
        }
    }
    if ($Mixed) {
        # an ID that two teams share (the first one gives the count) and a team with no ID
        [void]$list.Add((New-TeamObject ('{0:x8}-0000-4000-8000-{1:D12}' -f $EnvNo, 1) 'Duplicate of one' 0 @('Environment Maker') 999 $false))
        [void]$list.Add((New-TeamObject '' 'No ID' 0 @('System Administrator') 5 $false))
    }
    $script:DvTeams[$eid] = [pscustomobject]@{ EnvId = $eid; Read = $true; PrivRead = $true; HasMembershipType = $true; Teams = @($list); TeamsCapped = $false; AccessTeams = 0; AccessTeamsCapped = $false; CountsRead = $true; GuestState = 'Read'; GuestTeams = @{}; GuestsCapped = $false; Problems = @() }
}
Initialize-State
foreach ($n in 1..3) { Add-TeamSnapshot $n 40 -Mixed }
$script:DvTeams['e9999999-0000-4000-8000-000000000001'] = [pscustomobject]@{ EnvId = 'x'; Read = $false; PrivRead = $false; Teams = @((New-TeamObject 'aaaaaaaa-0000-4000-8000-000000000001' 'Never read' 0 @('System Administrator') 1 $false)) }
$script:DvTeams['e8888888-0000-4000-8000-000000000001'] = [pscustomobject]@{ EnvId = 'y'; Read = $true; PrivRead = $true; Teams = @((New-TeamObject 'bbbbbbbb-0000-4000-8000-000000000001' 'Unknown environment' 2 @('Environment Maker') 4 $false)) }
$teamRows = @(Get-AccessTeamRow)
$teamRef = @(Get-AccessTeamRowReference)
Assert-That ($teamRows.Count -gt 100 -and $teamRows.Count -eq $teamRef.Count -and (ConvertTo-Json -InputObject $teamRows -Depth 5 -Compress) -eq (ConvertTo-Json -InputObject $teamRef -Depth 5 -Compress)) "The team rows are exactly the rows the scan of the whole list made, for every shape of team (found $($teamRows.Count), expected $($teamRef.Count))."
Assert-That (@($teamRows | Where-Object { $_.Principal -eq 'Never read' }).Count -eq 0 -and @($teamRows | Where-Object { $_.Principal -eq 'Unknown environment' -and $_.Env -eq 'e8888888-0000-4000-8000-000000000001' -and $_.Members -eq '4' }).Count -eq 1) 'A team list whose roles were not read gives no rows, and an environment the run does not know is named by its ID.'
foreach ($tc in @(@{ Name = 'one environment with 1,500 teams that all hold a role'; Env = 1; Teams = 1500; Every = 1; Probe = 'Team 97'; Members = '97+' }, @{ Name = '10 environments with 500 teams each, one in ten holding a role'; Env = 10; Teams = 500; Every = 10; Probe = 'Team 100'; Members = '100' })) {
    Initialize-State
    foreach ($n in 1..$tc.Env) { Add-TeamSnapshot $n $tc.Teams $tc.Every }
    $swT = [System.Diagnostics.Stopwatch]::StartNew()
    $bigTeamRows = @(Get-AccessTeamRow)
    $secT = $swT.Elapsed.TotalSeconds
    $wantRows = [int]($tc.Env * [Math]::Ceiling($tc.Teams / $tc.Every))
    $probe = @($bigTeamRows | Where-Object { $_.Principal -eq $tc.Probe })
    Assert-That ($bigTeamRows.Count -eq $wantRows -and $probe.Count -ge 1 -and $probe[0].Members -eq $tc.Members) "The team rows of $($tc.Name) should be all there (found $($bigTeamRows.Count), expected $wantRows), with each member count and the cut ones marked."
    Assert-That ($secT -lt 12) "The member counts of $($tc.Name) should be found in seconds, not by scanning the list for every team (took $([Math]::Round($secT, 1)) s)."
}
Initialize-State

# 9b: an agent that does not report its Entra Agent ID is Not reported, never No, and the sentences say how many report one
function New-AgentViewItem {
    param([int]$N, [string]$EntraId = '')
    [pscustomobject]@{
        Agent = "Agent $N"; Id = ('c0000000-0000-4000-8000-{0:D12}' -f $N); EnvironmentId = 'e0000000-0000-4000-8000-0000000000d1'; Environment = 'Agent Env'; Owner = ''; CreatedIn = 'Copilot Studio'; Harness = ''; Orchestration = ''
        Auth = 'Microsoft Entra'; Channels = 'Teams'; LastPublished = '2026-01-01'; Created = '2025-01-01'; ViewerUsers = 1; ViewerGroups = 0; EntireTenant = $false; EditorUsers = 1; EditorGroups = 0; WebSearch = $false
        Quarantined = $false; IsManagedSolution = $null; Ops = @(); Model = 'gpt-4.1'; EntraAgentId = $EntraId; CreatedBy = ''; CapabilityOperations = $null; CapabilityConnectors = $null; ConnectorsReported = $false; ConnectorsListed = 0
        ViewersReported = $true; EditorsReported = $true
    }
}
$script:AgentView = @(1..250 | ForEach-Object { New-AgentViewItem $_ })
$reg250 = @(Get-AgentRiskRegister)
Assert-That ($reg250.Count -eq 250 -and @($reg250 | Where-Object { $_.EntraAgentIdentity -ne 'Not reported' }).Count -eq 0) 'An agent whose record has no Entra Agent ID says Not reported in the register, not No.'
$build250 = Get-HtmlAgentBuild $reg250
Assert-That ($build250.Contains('0 of 250 agents report an Entra Agent ID.') -and -not $build250.Contains('have an Entra Agent ID')) 'The page says that none of 250 agents report an Entra Agent ID, not that none has one.'
Assert-That ($build250 -match 'The inventory returned no value for [^<]*Entra Agent ID[^<]* for any agent\.') 'The page says when the inventory returned no Entra Agent ID for any agent.'
$script:AgentView = @((New-AgentViewItem 1 'd0000000-0000-4000-8000-000000000001'), (New-AgentViewItem 2), (New-AgentViewItem 3))
$reg3 = @(Get-AgentRiskRegister)
$build3 = Get-HtmlAgentBuild $reg3
Assert-That ($build3.Contains('1 of 3 agents reports an Entra Agent ID.') -and @($reg3 | Where-Object { $_.EntraAgentIdentity -eq 'Yes' }).Count -eq 1) 'One agent of three that reports an ID: the verb follows the count.'
$script:AgentView = @(New-AgentViewItem 1 'd0000000-0000-4000-8000-000000000001')
$reg1 = @(Get-AgentRiskRegister)
Assert-That ((Get-HtmlAgentBuild $reg1).Contains('1 of 1 agent reports an Entra Agent ID.')) 'One agent of one: the noun and the verb are singular.'
$dxA = Get-DocxPartXml { Get-DocxAgent ([pscustomobject]@{ AgentRisk = $reg250 }) }
$txA = Get-XmlText $dxA
Assert-That ($txA.Contains('0 of 250 agents report an Entra Agent ID.') -and -not $txA.Contains('have an Entra Agent ID')) 'The Word report says how many agents report an Entra Agent ID.'
$pxA = Get-PptxSlideXml { Add-PptxAgentSlide ([pscustomobject]@{ AgentRisk = $reg250 }) }
Assert-That ((Get-XmlText $pxA).Contains('0 of 250 agents report an Entra Agent ID.')) 'The deck says how many agents report an Entra Agent ID.'
Assert-That ($KpiInfo['Agents with an Entra Agent ID'].Basis -match 'report one' -and $KpiInfo['Agents with an Entra Agent ID'].Basis -notmatch 'counts as without') 'The basis of the Entra Agent ID key number says that an agent that does not report one is not counted as without one.'

# 9c: a table that is cut says so, in the page, the Word report and the deck
Assert-That ($build250.Contains('Showing the 100 highest of 250 agents; the full register is in agent-risk-register.csv.')) 'The build register of the Agents page says it holds the 100 highest of the 250 agents, and where the full register is.'
$reg30 = @($reg250 | Select-Object -First 30)
$build30 = Get-HtmlAgentBuild $reg30
Assert-That ($build30.Contains('The full register is in agent-risk-register.csv.') -and -not $build30.Contains('Showing the 100')) 'A register that is not cut does not say that it is.'
Assert-That ($txA.Contains('Showing the first 25 of 250 agents; the rest are in agent-risk-register.csv.')) 'The Word report says that it lists the first 25 of 250 agents.'
$txA10 = Get-XmlText (Get-DocxPartXml { Get-DocxAgent ([pscustomobject]@{ AgentRisk = @($reg250 | Select-Object -First 10) }) })
Assert-That ($txA10.Contains('Fields the inventory returns about each agent') -and $txA10 -notmatch 'first 25|Showing the first') 'The Word report does not claim a cut when all 10 agents are listed.'
Assert-That ((Get-XmlText $pxA).Contains('Showing the 5 highest-risk of 250 agents.')) 'The deck says that the table shows the 5 highest-risk of 250 agents.'
Initialize-State
$envs30 = @(1..30 | ForEach-Object { New-Env ('e0000000-0000-4000-8000-{0:D12}' -f (7000 + $_)) ('Profile Env {0:D2}' -f $_) 'Production' })
foreach ($e in $envs30) { $script:EnvMap[$e.Id] = $e }
$prof30 = @(Get-EnvironmentProfile)
Assert-That ($prof30.Count -eq 30) 'The profile has one row for each of the 30 environments.'
$txE = Get-XmlText (Get-DocxPartXml { Get-DocxEnvironment ([pscustomobject]@{ EnvProfile = $prof30 }) })
Assert-That ($txE.Contains('Showing the first 25 of 30 environments (highest risk first); environment-profile.csv has all of them.')) 'The Word report says that the table of who created each environment lists the first 25 of 30.'
$txE10 = Get-XmlText (Get-DocxPartXml { Get-DocxEnvironment ([pscustomobject]@{ EnvProfile = @($prof30 | Select-Object -First 10) }) })
Assert-That ($txE10.Contains('Who created each environment and how it is kept') -and $txE10 -notmatch 'Showing the first 25') 'The Word report does not claim a cut when all 10 environments are listed.'
$pxE = Get-PptxSlideXml { Add-PptxEnvironmentSlide ([pscustomobject]@{ EnvProfile = $prof30 }) }
Assert-That ((Get-XmlText $pxE).Contains('Showing the 5 highest-risk of 30 environments.')) 'The deck says that the table shows the 5 highest-risk of 30 environments.'
# the People page: more environments and more holders than a table of the Word report or the deck shows
Initialize-State
$cutEnvs = @(1..12 | ForEach-Object { New-Env ('e0000000-0000-4000-8000-{0:D12}' -f (3000 + $_)) ('Cut Env {0:D2}' -f $_) 'Production' -Host1 "cut$_" })
foreach ($e in $cutEnvs) { $script:EnvMap[$e.Id] = $e; Add-EnvFact $e.Id 'SysAdmins' (20 - [int]$e.Name.Substring(8)); Set-EnvRead $e '3.3', '5.4'; Add-AccessRow '6.1' $e 'Solo Admin' 'solo@contoso.test' 'User' 'System Administrator' 'Direct' }
foreach ($p in 1..12) { foreach ($e in @($cutEnvs[0], $cutEnvs[1])) { Add-AccessRow '6.1' $e "Person $p" "person$p@contoso.test" 'User' 'System Administrator' 'Direct' } }
foreach ($id in '6.1', '3.3', '5.4') { Add-AccessSource $id -Read 12 -Total 12 }
$mCutP = Get-PeopleModel
Assert-That ($mCutP.TopTotal -eq 13 -and @($mCutP.Top).Count -eq 10 -and @($mCutP.EnvRows).Count -eq 12) 'The model keeps the 10 people with the most places and says that there are 13.'
$mPeople = [pscustomobject]@{ People = $mCutP }
Assert-That ((Get-HtmlPeople $mPeople).Contains('Showing the 10 with the most places, of 13.')) 'The People page says that it shows the 10 people with the most places, of 13.'
$txP = Get-XmlText (Get-DocxPartXml { Get-DocxPeople $mPeople })
Assert-That ($txP.Contains('Showing the 10 with the most places, of 13.') -and $txP.Contains('Showing the 10 environments with the most System Administrators, of 12.')) 'The Word report says that it lists 10 of the 13 holders with the most places and 10 of the 12 environments.'
$pxP = Get-XmlText (Get-PptxSlideXml { Add-PptxPeopleSlide $mPeople })
Assert-That ($pxP.Contains('showing 5 of 13')) 'The deck says that the table shows 5 of the 13 holders with the most places.'
$txP2 = Get-XmlText (Get-DocxPartXml { Get-DocxPeople ([pscustomobject]@{ People = $m1 }) })
Assert-That ($txP2 -notmatch 'Showing the 10 environments' -and $txP2 -notmatch 'with the most places, of') 'The Word report does not claim a cut when everything is listed.'

# 9d: counts of one read as one
Initialize-State
$script:EnvMap = @{ $prod1.Id = $prod1 }
Add-Finding -Id '2.1' -Title 'Global Administrator: active members' -Status Pass
Add-Finding -Id '2.2' -Title 'Global Administrator: PIM just-in-time usage' -Status Info
Add-EntraAccess -Role 'Global Administrator' -Active @() -Eligible @(@{ principalId = 'a5555555-5555-4555-8555-0000000000a1' })
$mOne = Get-PeopleModel
Assert-That ($mOne.Unnamed -eq 1 -and (Get-Ledger $mOne 'Standing').Basis -eq '1 account is PIM eligible') 'One PIM eligible account: "1 account is PIM eligible".'
$htmlOne = (Get-HtmlPeople ([pscustomobject]@{ People = $mOne })); $docOne = Get-XmlText (Get-DocxPartXml { Get-DocxPeople ([pscustomobject]@{ People = $mOne }) })
Assert-That ($htmlOne.Contains('1 account holds an Entra admin role only as PIM eligible.') -and $docOne.Contains('1 account holds an Entra admin role only as PIM eligible.') -and $htmlOne -notmatch '1 account hold ' -and $docOne -notmatch '1 account hold ') 'One account with no name: "1 account holds", on the page and in the Word report.'
Add-EntraAccess -Role 'Global Administrator' -Active @() -Eligible @(@{ principalId = 'a5555555-5555-4555-8555-0000000000a2' }, @{ principalId = 'a5555555-5555-4555-8555-0000000000a3' })
$mThree = Get-PeopleModel
Assert-That ($mThree.Unnamed -eq 3 -and (Get-Ledger $mThree 'Standing').Basis -eq '3 accounts are PIM eligible' -and (Get-HtmlPeople ([pscustomobject]@{ People = $mThree })).Contains('3 accounts hold an Entra admin role only as PIM eligible.')) 'Three accounts with no name: "3 accounts hold", "3 accounts are PIM eligible".'
# every count at one, in every text of the page, the Word report and the deck: no plural noun or plural verb after a 1
$script:AgentView = @(New-AgentViewItem 1)
$regOne = @(Get-AgentRiskRegister)
$oneTexts = @(
    ([regex]::Replace(([regex]::Replace($htmlOne, "<span class='regcount'[^>]*>[^<]*</span>", ' ')), '<[^>]+>', ' ')), $docOne, ([regex]::Replace(([regex]::Replace((Get-HtmlAgentBuild $regOne), "<span class='regcount'[^>]*>[^<]*</span>", ' ')), '<[^>]+>', ' ')), (Get-XmlText (Get-DocxPartXml { Get-DocxAgent ([pscustomobject]@{ AgentRisk = $regOne }) })),
    (Get-XmlText (Get-PptxSlideXml { Add-PptxPeopleSlide ([pscustomobject]@{ People = $mOne }) })), (Get-XmlText (Get-PptxSlideXml { Add-PptxAgentSlide ([pscustomobject]@{ AgentRisk = $regOne }) }))
)
$singular = @('\b1 (accounts|people|environments|teams|agents|roles|rows|holders|groups|users|applications|guests|members|assignments|places)\b', '\b1 (?:of \d+ )?[A-Za-z]+ (?:are|hold|have)\b', '\b1 (?:are|hold|have)\b', '\b1 of \d+ agents report\b', '\b[01] of 1 agents\b')
$bad = @(foreach ($t in $oneTexts) { foreach ($pat in $singular) { foreach ($m in [regex]::Matches($t, $pat)) { $m.Value } } })
Assert-That ($bad.Count -eq 0) "No text should read a count of one as a plural (found: $(($bad | Select-Object -Unique) -join '; '))."
Initialize-State

# ---- 8: a large tenant
$rows = if ($Full) { 100000 } else { 20000 }
Initialize-State
$envCount = 200
$perEnv = [int][Math]::Ceiling($rows / $envCount)
$bigEnvs = @(1..$envCount | ForEach-Object { New-Env ('e0000000-0000-4000-8000-{0:D12}' -f (1000 + $_)) "Environment $_" $(if ($_ % 3 -eq 0) { 'Sandbox' } else { 'Production' }) })
foreach ($e in $bigEnvs) { $script:EnvMap[$e.Id] = $e }
Add-Finding -Id '2.1' -Title 'Global Administrator: active members' -Status Pass
Add-Finding -Id '2.2' -Title 'Global Administrator: PIM just-in-time usage' -Status Info
$sw = [System.Diagnostics.Stopwatch]::StartNew()
foreach ($e in $bigEnvs) {
    for ($i = 1; $i -le $perEnv; $i++) {
        $kind = $(if ($i % 7 -eq 0) { 'Group' } else { 'User' })
        Add-AccessRow '6.1' $e "Person $i" "person$($i % 4000)@contoso.test" 'User' $(if ($i % 5 -eq 0) { 'Environment Maker' } else { 'System Administrator' }) 'Direct'
    }
    Add-EnvFact $e.Id 'SysAdmins' $perEnv
}
foreach ($id in '6.1', '3.3', '5.4', '6.5') { Add-AccessSource $id -Read $envCount -Total $envCount }
$tFill = $sw.Elapsed.TotalSeconds
$sw.Restart()
$big = Get-PeopleModel
$tModel = $sw.Elapsed.TotalSeconds
Assert-That ($null -ne $big -and @($big.Rows).Count -ge ($rows * 0.9)) "Large tenant: the register should hold the rows (found $(@($big.Rows).Count))."
Assert-That ($tModel -lt $(if ($Full) { 240 } else { 90 })) "Large tenant: the model should build in reasonable time (took $([int]$tModel) s)."
$sw.Restart()
$bigDir = Join-Path $root 'big'
New-Item -ItemType Directory -Force -Path $bigDir | Out-Null
[void](Export-PeopleFile -Dir $bigDir -Model $big)
$tCsv = $sw.Elapsed.TotalSeconds
$csvFile = Get-Item -LiteralPath (Join-Path $bigDir 'privileged-access.csv')
$lineCount = 0; foreach ($l in [System.IO.File]::ReadLines($csvFile.FullName)) { $lineCount++ }
Assert-That ($lineCount -eq (@($big.Rows).Count + 1)) "Large tenant: the CSV file should hold every row and its header (found $lineCount lines)."
Assert-That ($tCsv -lt $(if ($Full) { 400 } else { 120 })) "Large tenant: the CSV file should be written in reasonable time (took $([int]$tCsv) s)."
$sw.Restart()
$bigHtml = Get-HtmlPeople @{ People = $big }
$tHtml = $sw.Elapsed.TotalSeconds
$sizeMb = [Math]::Round($bigHtml.Length / 1MB, 2)
Assert-That ($bigHtml.Length -lt 8MB -and $tHtml -lt 60) "Large tenant: the page should stay small and build quickly ($sizeMb MB, $([int]$tHtml) s)."
Assert-That ($bigHtml -match "data-limit='100'" -and @([regex]::Matches($bigHtml, "<tr(?: class='xrow')? data-kind=")).Count -eq $script:PeopleHtmlRows -and $bigHtml -match [regex]::Escape("report.html holds the first $($script:PeopleHtmlRows) of them")) 'Large tenant: the page holds a bounded number of rows, shows 100, and says where the rest is.'
Write-Host ("  Large tenant ({0:N0} rows): fill {1:N1} s, model {2:N1} s, CSV {3:N1} s ({4:N1} MB), page {5:N1} s ({6} MB)." -f @($big.Rows).Count, $tFill, $tModel, $tCsv, ($csvFile.Length / 1MB), $tHtml, $sizeMb)

if (-not $KeepReportPath) { Remove-Item -LiteralPath $root -Recurse -Force -ErrorAction SilentlyContinue }
if ($failures.Count -gt 0) {
    Write-Host "FAILED: $($failures.Count) of $checks check(s)." -ForegroundColor Red
    foreach ($f in $failures) { Write-Host "  - $f" -ForegroundColor Red }
    exit 1
}
Write-Host "OK: $checks check(s) passed." -ForegroundColor Green
