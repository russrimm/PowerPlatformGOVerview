<#
.SYNOPSIS
    Registers (or removes) a Windows Task Scheduler task that runs the GOVerview review every week or month, and optionally the alert after it.
.DESCRIPTION
    This is a companion of Invoke-PPCSReview.ps1, not part of the review. It changes only the Task Scheduler of this computer (and creates the output folder), never a tenant. Windows only;
    for Linux and macOS see docs\scheduling.md (cron and systemd timer examples).

    The task runs  pwsh -NoProfile -NonInteractive -File Invoke-PPCSReview.ps1 ...  in the folder <OutputRoot>\<slug>, so each run writes its own folder
    <OutputRoot>\<slug>\PPCS-Review-<yyyyMMdd-HHmmss> next to the earlier ones and the drift report finds them. With -Alert a second action runs Send-PPCSAlert.ps1 -Send after the review
    (Task Scheduler runs the actions one after the other, also when the first ends with a non-zero exit code, and "Last Run Result" then shows the exit code of the last action:
    0 nothing to alert, 10 alert raised, 1 error). With -WatchdogDays a second, daily task alerts when the newest run is older than that many days (the schedule stopped).

    No secret is stored in the task. The definition holds only the tenant, the client ID, a certificate thumbprint or path, folders and switches. Sign in without a person with
    -AuthMethod Certificate (recommended: the certificate stays in the certificate store of the account that runs the task), -AuthMethod ClientSecret (the review reads the secret from the
    environment variable PPCS_CLIENT_SECRET of that account) or -AuthMethod Az (an Az.Accounts session that is already signed in for that account). A certificate file given with
    -CertificatePath needs its password in PPCS_CERTIFICATE_PASSWORD. The alert reads the webhook from PPCS_ALERT_WEBHOOK the same way. See docs\scheduling.md and docs\service-principal.md.

    The task runs as the current user with the logon type Interactive: it starts only while that user is logged on, and needs no password. For a task that runs when nobody is logged on,
    use -LogonType S4U (no password is stored, but Windows gives the task no network access with the user's credentials or access to encrypted files, and the account needs the
    "Log on as a batch job" right) or -LogonType Password with -Credential (Windows keeps the password; it is never in the task definition).

    The task is defined with the Task Scheduler XML schema and registered with Register-ScheduledTask -Xml, because New-ScheduledTaskTrigger has no monthly trigger. Without -Alert and
    -WatchdogDays nothing but the review is scheduled. -WhatIf shows the task and its command lines and registers nothing. -Unregister removes the tasks again and never deletes a run folder.
.PARAMETER TenantId
    The tenant to review: a domain such as contoso.onmicrosoft.com or a tenant ID. Passed to the review as -TenantId. With -AuthMethod Certificate or ClientSecret it must be the domain (it has a dot) or the ID, not organizations, common or consumers: the review refuses those, and the task would end at its first run.
.PARAMETER AuthMethod
    Certificate, ClientSecret or Az: the unattended sign-in methods of the review.
.PARAMETER ClientId
    The application (client) ID of the app registration. Required for Certificate and ClientSecret.
.PARAMETER CertificateThumbprint
    The thumbprint of the certificate (for -AuthMethod Certificate). The review looks for it in the Current User store of the account that runs the task (Cert:\CurrentUser\My) and then in the computer store (Cert:\LocalMachine\My).
.PARAMETER CertificatePath
    A certificate file instead of a thumbprint. Its password must be in PPCS_CERTIFICATE_PASSWORD for the account that runs the task.
.PARAMETER OutputRoot
    The folder that holds one folder for each tenant. The run folders go to <OutputRoot>\<slug>\PPCS-Review-<timestamp>. Keep it in a protected location: it holds tenant data.
.PARAMETER Slug
    The short name of the tenant folder: lower-case letters, digits and hyphens. Default: the first part of -TenantId (contoso.onmicrosoft.com gives contoso).
.PARAMETER Frequency
    Monthly (default; right for governance) or Weekly (for a hot tenant).
.PARAMETER DayOfMonth
    For a monthly schedule, the day 1 to 28, or Last. Default 1.
.PARAMETER DayOfWeek
    For a weekly schedule, the day. Default Monday.
.PARAMETER At
    The local time of day, HH:mm. Default 06:00. The first run is on the first matching day after today.
.PARAMETER RandomDelayMinutes
    Spread the start by a random time of up to this many minutes (0 for none), so that many tenants do not all start at once.
.PARAMETER TimeLimitHours
    Stop the review when it runs longer than this. Default 4. A tenant with 500 environments can need about 2.5 hours (see "What it costs" in the README).
.PARAMETER FailOn
    The -FailOn level of the review (None, Critical, High, Medium or Low). Default None. The alert's Gate rule can only fire when this is set.
.PARAMETER ReviewArgument
    More arguments for the review, for example -ReviewArgument '-Profile','Quick'. Never put a secret here: a command line is visible.
.PARAMETER Alert
    Run Send-PPCSAlert.ps1 -Send after the review. Needs -AlertTarget and PPCS_ALERT_WEBHOOK in the environment of the account that runs the task.
.PARAMETER AlertTarget
    Teams, Slack or Generic: the shape of the payload. Required with -Alert or -WatchdogDays.
.PARAMETER AlertArgument
    More arguments for Send-PPCSAlert.ps1, for example -AlertArgument '-ScoreDropPoints','3'.
.PARAMETER WatchdogDays
    Also register a daily task that alerts when the newest run is older than this many days (0 for none). Use about 40 for a monthly schedule and 10 for a weekly one.
.PARAMETER WatchdogAt
    The local time of day of the watchdog, HH:mm. Default 08:00.
.PARAMETER LogonType
    Interactive (default), S4U or Password. See the description.
.PARAMETER Credential
    The account and its Windows password, for -LogonType Password, or S4U for another account. The password is passed to Task Scheduler and is not part of the task definition.
.PARAMETER ScriptPath
    The review script. Default: Invoke-PPCSReview.ps1 in the folder above this one.
.PARAMETER PwshPath
    The PowerShell 7 executable. Default: pwsh.exe as found on the path. Give a path that does not change when PowerShell updates.
.PARAMETER TaskName
    The name of the task. Default: GOVerview review - <slug>. The watchdog is named like the task with " (watchdog)" added.
.PARAMETER TaskPath
    The Task Scheduler folder. Default \GOVerview\.
.PARAMETER Unregister
    Remove the task and its watchdog (name them with -Slug, -TenantId or -TaskName). Run folders are never deleted.
.PARAMETER PassThru
    Return an object that describes the task (including its XML) instead of only printing it.
.EXAMPLE
    .\companions\Register-PPCSSchedule.ps1 -TenantId contoso.onmicrosoft.com -AuthMethod Certificate -ClientId 00000000-0000-0000-0000-000000000000 `
        -CertificateThumbprint 0123456789ABCDEF0123456789ABCDEF01234567 -OutputRoot D:\Reviews -FailOn High -Alert -AlertTarget Teams -WatchdogDays 40 -WhatIf
    Shows the monthly task, its alert action and a watchdog, and registers nothing. Run it again without -WhatIf to register.
.EXAMPLE
    .\companions\Register-PPCSSchedule.ps1 -Unregister -Slug contoso
    Removes the task and its watchdog.
#>
#requires -Version 7.0
[CmdletBinding(SupportsShouldProcess, DefaultParameterSetName = 'Register')]
param(
    [Parameter(ParameterSetName = 'Register', Mandatory)]
    [Parameter(ParameterSetName = 'Unregister')]
    [ValidatePattern('^[A-Za-z0-9][A-Za-z0-9.\-]{0,253}$')]
    [string]$TenantId,
    [Parameter(ParameterSetName = 'Register', Mandatory)]
    [ValidateSet('Certificate', 'ClientSecret', 'Az')]
    [string]$AuthMethod,
    [Parameter(ParameterSetName = 'Register')]
    [ValidatePattern('^[0-9a-fA-F]{8}-([0-9a-fA-F]{4}-){3}[0-9a-fA-F]{12}$')]
    [string]$ClientId,
    [Parameter(ParameterSetName = 'Register')]
    [ValidatePattern('^[0-9a-fA-F]{40}$')]
    [string]$CertificateThumbprint,
    [Parameter(ParameterSetName = 'Register')]
    [string]$CertificatePath,
    [Parameter(ParameterSetName = 'Register', Mandatory)]
    [string]$OutputRoot,
    [Parameter(ParameterSetName = 'Register')]
    [Parameter(ParameterSetName = 'Unregister')]
    [ValidatePattern('^[a-z0-9][a-z0-9\-]{0,39}$')]
    [string]$Slug,
    [Parameter(ParameterSetName = 'Register')]
    [ValidateSet('Monthly', 'Weekly')]
    [string]$Frequency = 'Monthly',
    [Parameter(ParameterSetName = 'Register')]
    [ValidatePattern('^([1-9]|1\d|2[0-8]|Last)$')]
    [string]$DayOfMonth = '1',
    [Parameter(ParameterSetName = 'Register')]
    [DayOfWeek]$DayOfWeek = [DayOfWeek]::Monday,
    [Parameter(ParameterSetName = 'Register')]
    [ValidatePattern('^([01]?\d|2[0-3]):[0-5]\d$')]
    [string]$At = '06:00',
    [Parameter(ParameterSetName = 'Register')]
    [ValidateRange(0, 720)]
    [int]$RandomDelayMinutes = 0,
    [Parameter(ParameterSetName = 'Register')]
    [ValidateRange(1, 72)]
    [int]$TimeLimitHours = 4,
    [Parameter(ParameterSetName = 'Register')]
    [ValidateSet('None', 'Critical', 'High', 'Medium', 'Low')]
    [string]$FailOn = 'None',
    [Parameter(ParameterSetName = 'Register')]
    [string[]]$ReviewArgument = @(),
    [Parameter(ParameterSetName = 'Register')]
    [switch]$Alert,
    [Parameter(ParameterSetName = 'Register')]
    [ValidateSet('Generic', 'Teams', 'Slack')]
    [string]$AlertTarget,
    [Parameter(ParameterSetName = 'Register')]
    [string[]]$AlertArgument = @(),
    [Parameter(ParameterSetName = 'Register')]
    [ValidateRange(0, 3650)]
    [int]$WatchdogDays = 0,
    [Parameter(ParameterSetName = 'Register')]
    [ValidatePattern('^([01]?\d|2[0-3]):[0-5]\d$')]
    [string]$WatchdogAt = '08:00',
    [Parameter(ParameterSetName = 'Register')]
    [ValidateSet('Interactive', 'S4U', 'Password')]
    [string]$LogonType = 'Interactive',
    [Parameter(ParameterSetName = 'Register')]
    [pscredential]$Credential,
    [Parameter(ParameterSetName = 'Register')]
    [string]$ScriptPath,
    [Parameter(ParameterSetName = 'Register')]
    [string]$PwshPath,
    [Parameter(ParameterSetName = 'Register')]
    [Parameter(ParameterSetName = 'Unregister')]
    [ValidatePattern('^[^\\/:*?"<>|]{1,200}$')]
    [string]$TaskName,
    [Parameter(ParameterSetName = 'Register')]
    [Parameter(ParameterSetName = 'Unregister')]
    [ValidatePattern('^\\([^\\/:*?"<>|]+\\)*$')]
    [string]$TaskPath = '\GOVerview\',
    [Parameter(ParameterSetName = 'Unregister', Mandatory)]
    [switch]$Unregister,
    [Parameter(ParameterSetName = 'Register')]
    [switch]$PassThru
)

$ErrorActionPreference = 'Stop'
$Invariant = [Globalization.CultureInfo]::InvariantCulture
$Namespace = 'http://schemas.microsoft.com/windows/2004/02/mit/task'
$MonthName = @('January', 'February', 'March', 'April', 'May', 'June', 'July', 'August', 'September', 'October', 'November', 'December')

function Write-ScheduleLine {
    param([string]$Text = '')
    Write-Information -MessageData $Text -InformationAction Continue
}

function ConvertTo-ScheduleError {
    param([string]$What, [string]$Try)
    $e = [System.InvalidOperationException]::new($What)
    $e.Data['Try'] = $Try
    return $e
}

# The short name of the tenant folder: the first label of a domain (the whole domain unless it ends in .onmicrosoft.com), or the tenant ID, in lower case with hyphens.
function Get-TenantSlug {
    param([string]$Text)
    $t = $Text.ToLowerInvariant()
    if ($t.EndsWith('.onmicrosoft.com')) { $t = $t.Substring(0, $t.Length - '.onmicrosoft.com'.Length) }
    $s = ([regex]::Replace($t, '[^a-z0-9]+', '-')).Trim('-')
    if ($s.Length -gt 40) { $s = $s.Substring(0, 40).TrimEnd('-') }
    return $s
}

# One argument of a command line, quoted the way Windows splits it (CommandLineToArgvW): spaces and quotes are safe, backslashes before a quote are doubled.
function ConvertTo-ArgumentText {
    param([string]$Value)
    if ($Value -match '^[A-Za-z0-9_.:\\/@+\-]+$') { return $Value }
    $v = [regex]::Replace($Value, '(\\*)"', '$1$1\"')
    $v = [regex]::Replace($v, '(\\+)$', '$1$1')
    return '"' + $v + '"'
}

function Test-ArgumentList {
    param([string[]]$Argument, [string]$Name)
    foreach ($a in @($Argument)) { if ($a -ieq "-$Name") { return $true } }
    return $false
}

function Assert-PlainText {
    param([string]$Value, [string]$Name)
    if ($Value -match '[\x00-\x1F]') { throw (ConvertTo-ScheduleError "$Name holds a control character or a line break." 'Give a single line of text.') }
}

function ConvertTo-XmlText {
    param([string]$Text)
    return [System.Security.SecurityElement]::Escape($Text)
}

# The task as Task Scheduler XML (the schema is documented on Microsoft Learn: Task Scheduler Schema). The start time has no offset, so the task keeps its local time of day through
# daylight saving changes.
function Get-TaskXml {
    param([string]$Description, [datetime]$Start, [string]$Kind, [string]$Day, [DayOfWeek]$Weekday, [int]$RandomDelayMinute, [string]$UserId, [string]$Logon, [int]$TimeLimitHour, $Action)
    $schedule = switch ($Kind) {
        'Monthly' { "<ScheduleByMonth><DaysOfMonth><Day>$Day</Day></DaysOfMonth><Months>$(($MonthName | ForEach-Object { "<$_ />" }) -join '')</Months></ScheduleByMonth>" }
        'Weekly' { "<ScheduleByWeek><WeeksInterval>1</WeeksInterval><DaysOfWeek><$Weekday /></DaysOfWeek></ScheduleByWeek>" }
        default { '<ScheduleByDay><DaysInterval>1</DaysInterval></ScheduleByDay>' }
    }
    $delay = if ($RandomDelayMinute -gt 0) { "<RandomDelay>PT${RandomDelayMinute}M</RandomDelay>" } else { '' }
    $logonToken = switch ($Logon) { 'Interactive' { 'InteractiveToken' } default { $Logon } }
    $exec = ($Action | ForEach-Object {
            "<Exec><Command>$(ConvertTo-XmlText $_.Command)</Command><Arguments>$(ConvertTo-XmlText $_.Arguments)</Arguments><WorkingDirectory>$(ConvertTo-XmlText $_.WorkingDirectory)</WorkingDirectory></Exec>"
        }) -join ''
    $xml = @"
<Task version="1.2" xmlns="$Namespace">
  <RegistrationInfo><Description>$(ConvertTo-XmlText $Description)</Description></RegistrationInfo>
  <Triggers>
    <CalendarTrigger>
      <StartBoundary>$($Start.ToString('s', $Invariant))</StartBoundary>
      <Enabled>true</Enabled>
      $delay
      $schedule
    </CalendarTrigger>
  </Triggers>
  <Principals><Principal id="Author"><UserId>$(ConvertTo-XmlText $UserId)</UserId><LogonType>$logonToken</LogonType><RunLevel>LeastPrivilege</RunLevel></Principal></Principals>
  <Settings>
    <MultipleInstancesPolicy>IgnoreNew</MultipleInstancesPolicy>
    <DisallowStartIfOnBatteries>false</DisallowStartIfOnBatteries>
    <StopIfGoingOnBatteries>false</StopIfGoingOnBatteries>
    <AllowHardTerminate>true</AllowHardTerminate>
    <StartWhenAvailable>true</StartWhenAvailable>
    <RunOnlyIfNetworkAvailable>true</RunOnlyIfNetworkAvailable>
    <AllowStartOnDemand>true</AllowStartOnDemand>
    <Enabled>true</Enabled>
    <Hidden>false</Hidden>
    <ExecutionTimeLimit>PT${TimeLimitHour}H</ExecutionTimeLimit>
  </Settings>
  <Actions Context="Author">$exec</Actions>
</Task>
"@
    # A mistake here is found before anything is registered: the text must be well-formed XML.
    $check = [xml]::new()
    $check.LoadXml($xml)
    return $xml
}

function Get-PwshPath {
    $cmd = Get-Command -Name 'pwsh.exe' -CommandType Application -ErrorAction SilentlyContinue | Select-Object -First 1
    if ($cmd) { return $cmd.Source }
    return (Join-Path $PSHOME 'pwsh.exe')
}

# The first day on or after the start that the schedule matches, so the plan can say when the first run is.
function Get-FirstRunDate {
    param([datetime]$Start, [string]$Kind, [string]$Day, [DayOfWeek]$Weekday)
    for ($i = 0; $i -lt 400; $i++) {
        $d = $Start.Date.AddDays($i)
        if ($Kind -eq 'Weekly' -and $d.DayOfWeek -eq $Weekday) { return $d }
        if ($Kind -eq 'Monthly') {
            $want = if ($Day -eq 'Last') { [DateTime]::DaysInMonth($d.Year, $d.Month) } else { [int]$Day }
            if ($d.Day -eq $want) { return $d }
        }
        if ($Kind -eq 'Daily') { return $d }
    }
    return $Start.Date
}

# The environment variable of the account that runs the task. Only whether it exists is read, never its value.
function Test-AccountVariable {
    param([string]$Name)
    foreach ($scope in 'Process', 'User', 'Machine') { if ([Environment]::GetEnvironmentVariable($Name, $scope)) { return $true } }
    return $false
}

# The rule of Test-AuthSetting in Invoke-PPCSReview.ps1: an application has no home tenant, so it signs in to one tenant, named by its ID or by a domain name with at least two labels.
# organizations, common and consumers are refused, and so is a name without a dot.
function Test-ApplicationTenant {
    param([string]$Tenant)
    if ($Tenant -match '^(organizations|common|consumers)$') { return $false }
    if ($Tenant -match '^[0-9a-fA-F]{8}-[0-9a-fA-F]{4}-[0-9a-fA-F]{4}-[0-9a-fA-F]{4}-[0-9a-fA-F]{12}$') { return $true }
    return [bool]($Tenant -match '^[A-Za-z0-9]([A-Za-z0-9-]*[A-Za-z0-9])?(\.[A-Za-z0-9]([A-Za-z0-9-]*[A-Za-z0-9])?)+$')
}

function Get-SchedulePlan {
    param([System.Collections.IDictionary]$Option)
    $o = $Option
    $slug = if ($o.Slug) { $o.Slug } else { Get-TenantSlug $o.TenantId }
    if (-not $slug) { throw (ConvertTo-ScheduleError 'A folder name for the tenant could not be made from -TenantId.' 'Give -Slug: lower-case letters, digits and hyphens.') }
    $name = if ($o.TaskName) { $o.TaskName } else { "GOVerview review - $slug" }
    $plan = [ordered]@{ Slug = $slug; TaskName = $name; TaskPath = $o.TaskPath; WatchdogName = "$name (watchdog)" }
    if ($o.Unregister) { return [pscustomobject]$plan }

    foreach ($pair in @(@('OutputRoot', $o.OutputRoot), @('CertificatePath', $o.CertificatePath), @('ScriptPath', $o.ScriptPath), @('PwshPath', $o.PwshPath))) { Assert-PlainText ([string]$pair[1]) $pair[0] }
    foreach ($a in @($o.ReviewArgument) + @($o.AlertArgument)) { Assert-PlainText ([string]$a) 'An extra argument' }

    # ---- the sign-in
    if ($o.AuthMethod -in @('Certificate', 'ClientSecret') -and -not $o.ClientId) { throw (ConvertTo-ScheduleError "-AuthMethod $($o.AuthMethod) needs -ClientId." 'Give the application (client) ID of the app registration.') }
    if ($o.AuthMethod -in @('Certificate', 'ClientSecret') -and -not (Test-ApplicationTenant $o.TenantId)) { throw (ConvertTo-ScheduleError "-TenantId '$($o.TenantId)' is not a tenant an application can sign in to, and the review refuses it at its first run." 'Give the tenant domain (contoso.onmicrosoft.com) or the tenant ID (a GUID), not organizations, common, consumers or a name without a dot.') }
    if ($o.AuthMethod -eq 'Certificate') {
        if (-not $o.CertificateThumbprint -and -not $o.CertificatePath) { throw (ConvertTo-ScheduleError '-AuthMethod Certificate needs a certificate.' 'Give -CertificateThumbprint (a certificate in the Current User store of the account that runs the task, or in the computer store) or -CertificatePath.') }
        if ($o.CertificateThumbprint -and $o.CertificatePath) { throw (ConvertTo-ScheduleError 'Both -CertificateThumbprint and -CertificatePath were given.' 'Give only one of them.') }
    }
    elseif ($o.CertificateThumbprint -or $o.CertificatePath) { throw (ConvertTo-ScheduleError '-CertificateThumbprint and -CertificatePath belong to -AuthMethod Certificate.' 'Use -AuthMethod Certificate, or leave the certificate out.') }
    if ($o.AuthMethod -eq 'Az' -and $o.ClientId) { throw (ConvertTo-ScheduleError '-ClientId does not belong to -AuthMethod Az, which uses the session that is already signed in.' 'Leave -ClientId out, or use -AuthMethod Certificate or ClientSecret.') }

    # ---- the account
    $account = [Security.Principal.WindowsIdentity]::GetCurrent().Name
    if ($o.Credential) {
        if ($o.LogonType -eq 'Interactive') { throw (ConvertTo-ScheduleError '-Credential does not go with -LogonType Interactive, which runs only while the current user is logged on and needs no password.' 'Use -LogonType Password (or S4U) with -Credential, or leave -Credential out.') }
        $account = $o.Credential.UserName
    }
    elseif ($o.LogonType -eq 'Password') { throw (ConvertTo-ScheduleError '-LogonType Password needs -Credential.' 'Give -Credential (Get-Credential), or use -LogonType Interactive or S4U for the current user.') }

    # ---- alert and watchdog
    if (($o.Alert -or $o.WatchdogDays -gt 0) -and -not $o.AlertTarget) { throw (ConvertTo-ScheduleError 'The alert needs to know where it goes.' 'Give -AlertTarget Teams, Slack or Generic.') }
    if ($o.AlertTarget -and -not ($o.Alert -or $o.WatchdogDays -gt 0)) { throw (ConvertTo-ScheduleError '-AlertTarget does nothing without -Alert or -WatchdogDays.' 'Add -Alert (alert after every run) or -WatchdogDays (alert when the schedule stops).') }
    if ($o.AlertArgument.Count -gt 0 -and -not $o.Alert) { throw (ConvertTo-ScheduleError '-AlertArgument does nothing without -Alert.' 'Add -Alert, or leave -AlertArgument out.') }

    # ---- the scripts and the folders
    $review = if ($o.ScriptPath) { $o.ScriptPath } else { Join-Path (Split-Path -Parent $PSScriptRoot) 'Invoke-PPCSReview.ps1' }
    $review = $ExecutionContext.SessionState.Path.GetUnresolvedProviderPathFromPSPath($review)
    if (-not (Test-Path -LiteralPath $review -PathType Leaf)) { throw (ConvertTo-ScheduleError "The review script was not found: $review" 'Give -ScriptPath the path of Invoke-PPCSReview.ps1.') }
    $alertScript = Join-Path $PSScriptRoot 'Send-PPCSAlert.ps1'
    if (($o.Alert -or $o.WatchdogDays -gt 0) -and -not (Test-Path -LiteralPath $alertScript -PathType Leaf)) { throw (ConvertTo-ScheduleError "The alert script was not found: $alertScript" 'Keep Send-PPCSAlert.ps1 in the same folder as this script.') }
    $pwsh = if ($o.PwshPath) { $ExecutionContext.SessionState.Path.GetUnresolvedProviderPathFromPSPath($o.PwshPath) } else { Get-PwshPath }
    if (-not (Test-Path -LiteralPath $pwsh -PathType Leaf)) { throw (ConvertTo-ScheduleError "PowerShell 7 was not found: $pwsh" 'Give -PwshPath the path of pwsh.exe.') }
    $root = $ExecutionContext.SessionState.Path.GetUnresolvedProviderPathFromPSPath($o.OutputRoot)
    $folder = Join-Path $root $slug

    # ---- the command lines (no secret in any of them)
    $reviewArg = @('-NoProfile', '-NonInteractive', '-File', (ConvertTo-ArgumentText $review), '-TenantId', (ConvertTo-ArgumentText $o.TenantId), '-AuthMethod', $o.AuthMethod)
    if ($o.ClientId) { $reviewArg += @('-ClientId', $o.ClientId) }
    if ($o.CertificateThumbprint) { $reviewArg += @('-CertificateThumbprint', $o.CertificateThumbprint) }
    if ($o.CertificatePath) { $reviewArg += @('-CertificatePath', (ConvertTo-ArgumentText $o.CertificatePath)) }
    if ($o.FailOn -ne 'None') { $reviewArg += @('-FailOn', $o.FailOn) }
    $reviewArg += '-Quiet'
    foreach ($a in @($o.ReviewArgument)) { $reviewArg += (ConvertTo-ArgumentText $a) }
    $actions = @([pscustomobject]@{ Command = $pwsh; Arguments = ($reviewArg -join ' '); WorkingDirectory = $folder })
    if ($o.Alert) {
        $alertArg = @('-NoProfile', '-NonInteractive', '-File', (ConvertTo-ArgumentText $alertScript), '-RunPath', (ConvertTo-ArgumentText $folder), '-Target', $o.AlertTarget, '-Send')
        if (-not (Test-ArgumentList $o.AlertArgument 'MaxRunAgeDays')) { $alertArg += @('-MaxRunAgeDays', '1') }
        foreach ($a in @($o.AlertArgument)) { $alertArg += (ConvertTo-ArgumentText $a) }
        $actions += [pscustomobject]@{ Command = $pwsh; Arguments = ($alertArg -join ' '); WorkingDirectory = $folder }
    }

    # ---- when
    $atTime = [datetime]::ParseExact($o.At, 'H:mm', $Invariant)
    $start = (Get-Date).Date.AddDays(1).Add($atTime.TimeOfDay)
    $scheduleText = if ($o.Frequency -eq 'Monthly') { "monthly on $(if ($o.DayOfMonth -eq 'Last') { 'the last day' } else { "day $($o.DayOfMonth)" }) of the month" } else { "weekly on $($o.DayOfWeek)" }
    $scheduleText += " at $($atTime.ToString('HH:mm', $Invariant)) local time" + $(if ($o.RandomDelayMinutes -gt 0) { ", plus a random delay of up to $($o.RandomDelayMinutes) minutes" } else { '' })
    $description = "GOVerview governance review of tenant folder '$slug' ($($o.Frequency.ToLowerInvariant())). Runs the read-only Invoke-PPCSReview.ps1. No secret is stored in this task."
    $xml = Get-TaskXml -Description $description -Start $start -Kind $o.Frequency -Day $o.DayOfMonth -Weekday $o.DayOfWeek -RandomDelayMinute $o.RandomDelayMinutes -UserId $account -Logon $o.LogonType -TimeLimitHour $o.TimeLimitHours -Action $actions
    $plan['Account'] = $account
    $plan['LogonType'] = $o.LogonType
    $plan['Schedule'] = $scheduleText
    $plan['FirstRun'] = (Get-FirstRunDate -Start $start -Kind $o.Frequency -Day $o.DayOfMonth -Weekday $o.DayOfWeek).ToString('yyyy-MM-dd', $Invariant)
    $plan['RunFolder'] = $folder
    $plan['TimeLimitHours'] = $o.TimeLimitHours
    $plan['Pwsh'] = $pwsh
    $plan['Actions'] = @($actions | ForEach-Object { "$(ConvertTo-ArgumentText $_.Command) $($_.Arguments)" })
    $plan['Xml'] = $xml
    $plan['WatchdogXml'] = ''
    $plan['WatchdogActions'] = @()
    if ($o.WatchdogDays -gt 0) {
        $dogArg = @('-NoProfile', '-NonInteractive', '-File', (ConvertTo-ArgumentText $alertScript), '-RunPath', (ConvertTo-ArgumentText $folder), '-Rule', 'Age', '-MaxRunAgeDays', [string]$o.WatchdogDays, '-Target', $o.AlertTarget, '-Send')
        $dogAction = @([pscustomobject]@{ Command = $pwsh; Arguments = ($dogArg -join ' '); WorkingDirectory = $folder })
        $dogAt = [datetime]::ParseExact($o.WatchdogAt, 'H:mm', $Invariant)
        $dogStart = (Get-Date).Date.AddDays(1).Add($dogAt.TimeOfDay)
        $plan['WatchdogXml'] = Get-TaskXml -Description "GOVerview watchdog for tenant folder '$slug': alerts when the newest review run is older than $($o.WatchdogDays) days." -Start $dogStart -Kind 'Daily' -Day '1' -Weekday ([DayOfWeek]::Monday) -RandomDelayMinute 0 -UserId $account -Logon $o.LogonType -TimeLimitHour 1 -Action $dogAction
        $plan['WatchdogActions'] = @("$(ConvertTo-ArgumentText $pwsh) $($dogAction[0].Arguments)")
        $plan['WatchdogSchedule'] = "daily at $($dogAt.ToString('HH:mm', $Invariant)) local time (alerts when the newest run is older than $($o.WatchdogDays) days)"
    }
    $plan['Warnings'] = @()
    $warn = New-Object System.Collections.ArrayList
    if ($pwsh -match '\\WindowsApps\\Microsoft\.PowerShell_\d+\.\d+') { [void]$warn.Add('The PowerShell path is the versioned Microsoft Store package folder, which changes when PowerShell updates and then breaks the task. Give -PwshPath a path that stays (a PowerShell 7 installed from the MSI package is in C:\Program Files\PowerShell\7).') }
    if ($o.AuthMethod -eq 'ClientSecret' -and -not $o.Credential -and -not (Test-AccountVariable 'PPCS_CLIENT_SECRET')) { [void]$warn.Add('PPCS_CLIENT_SECRET is not set for this account (checked in the process, user and machine environment). Set it for the account that runs the task; it is never part of the task. Certificate sign-in is the recommended method.') }
    if (($o.Alert -or $o.WatchdogDays -gt 0) -and -not $o.Credential -and -not (Test-AccountVariable 'PPCS_ALERT_WEBHOOK')) { [void]$warn.Add('PPCS_ALERT_WEBHOOK is not set for this account. Until it is, the alert action ends with exit code 1 and sends nothing.') }
    if ($o.LogonType -eq 'Interactive') { [void]$warn.Add('The task runs only while this user is logged on (-LogonType Interactive). A run that is missed starts when the user next logs on.') }
    $plan['Warnings'] = $warn.ToArray()
    return [pscustomobject]$plan
}

function Write-SchedulePlan {
    param($Plan)
    Write-ScheduleLine "Task:       $($Plan.TaskPath)$($Plan.TaskName)"
    Write-ScheduleLine "Schedule:   $($Plan.Schedule)"
    Write-ScheduleLine "First run:  $($Plan.FirstRun) (the task keeps its local time of day through daylight saving changes)"
    Write-ScheduleLine "Account:    $($Plan.Account) ($($Plan.LogonType))"
    Write-ScheduleLine "Run folder: $($Plan.RunFolder)\PPCS-Review-<yyyyMMdd-HHmmss>"
    Write-ScheduleLine "Time limit: $($Plan.TimeLimitHours) hours"
    $n = 0
    foreach ($a in @($Plan.Actions)) { $n++; Write-ScheduleLine "Action ${n}:   $a" }
    if ($Plan.WatchdogActions.Count -gt 0) {
        Write-ScheduleLine "Watchdog:   $($Plan.TaskPath)$($Plan.WatchdogName), $($Plan.WatchdogSchedule)"
        Write-ScheduleLine "Action:     $($Plan.WatchdogActions[0])"
    }
    foreach ($w in @($Plan.Warnings)) { Write-ScheduleLine "Note:       $w" }
}

# ---------------------------------------------------------------- run
$Option = [ordered]@{
    TenantId = $TenantId; AuthMethod = $AuthMethod; ClientId = $ClientId; CertificateThumbprint = $CertificateThumbprint; CertificatePath = $CertificatePath; OutputRoot = $OutputRoot
    Slug = $Slug; Frequency = $Frequency; DayOfMonth = $DayOfMonth; DayOfWeek = $DayOfWeek; At = $At; RandomDelayMinutes = $RandomDelayMinutes; TimeLimitHours = $TimeLimitHours
    FailOn = $FailOn; ReviewArgument = @($ReviewArgument); Alert = [bool]$Alert; AlertTarget = $AlertTarget; AlertArgument = @($AlertArgument); WatchdogDays = $WatchdogDays; WatchdogAt = $WatchdogAt
    LogonType = $LogonType; Credential = $Credential; ScriptPath = $ScriptPath; PwshPath = $PwshPath; TaskName = $TaskName; TaskPath = $TaskPath; Unregister = [bool]$Unregister
}

if (-not $env:PPCS_SCHEDULE_DOTSOURCE) {
    $exitCode = 0
    try {
        if (-not $IsWindows) { throw (ConvertTo-ScheduleError 'Task Scheduler is a Windows feature.' 'On Linux and macOS use cron or a systemd timer: docs/scheduling.md has examples.') }
        if ($Unregister -and -not $Slug -and -not $TaskName -and -not $TenantId) { throw (ConvertTo-ScheduleError '-Unregister needs to know which task.' 'Give -Slug (or -TenantId, from which the slug is made) or -TaskName.') }
        $plan = Get-SchedulePlan -Option $Option
        if ($Unregister) {
            foreach ($n in @($plan.TaskName, $plan.WatchdogName)) {
                $found = Get-ScheduledTask -TaskName $n -TaskPath $plan.TaskPath -ErrorAction SilentlyContinue
                if (-not $found) { Write-ScheduleLine "Not found, nothing to remove: $($plan.TaskPath)$n"; continue }
                if ($PSCmdlet.ShouldProcess("$($plan.TaskPath)$n", 'Unregister the scheduled task')) {
                    Unregister-ScheduledTask -TaskName $n -TaskPath $plan.TaskPath -Confirm:$false
                    Write-ScheduleLine "Removed: $($plan.TaskPath)$n"
                }
            }
            Write-ScheduleLine 'Run folders were not touched.'
        }
        else {
            Write-SchedulePlan $plan
            $registered = $false
            $credentialParam = @{}
            if ($Credential) { $credentialParam = @{ User = $Credential.UserName; Password = $Credential.GetNetworkCredential().Password } }
            if ($PSCmdlet.ShouldProcess("$($plan.TaskPath)$($plan.TaskName)", 'Register the scheduled task')) {
                [void](New-Item -ItemType Directory -Path $plan.RunFolder -Force)
                [void](Register-ScheduledTask -TaskName $plan.TaskName -TaskPath $plan.TaskPath -Xml $plan.Xml -Force @credentialParam)
                $registered = $true
                Write-ScheduleLine ''
                Write-ScheduleLine "Registered. See it with:  schtasks /query /tn `"$($plan.TaskPath)$($plan.TaskName)`" /v /fo list   (or Get-ScheduledTaskInfo -TaskName '$($plan.TaskName)' -TaskPath '$($plan.TaskPath)')"
                Write-ScheduleLine "Run it now with:        Start-ScheduledTask -TaskName '$($plan.TaskName)' -TaskPath '$($plan.TaskPath)'"
                Write-ScheduleLine "Remove it with:         .\companions\Register-PPCSSchedule.ps1 -Unregister -Slug $($plan.Slug)"
            }
            if ($plan.WatchdogXml -and $PSCmdlet.ShouldProcess("$($plan.TaskPath)$($plan.WatchdogName)", 'Register the scheduled task')) {
                [void](Register-ScheduledTask -TaskName $plan.WatchdogName -TaskPath $plan.TaskPath -Xml $plan.WatchdogXml -Force @credentialParam)
                Write-ScheduleLine "Registered the watchdog: $($plan.TaskPath)$($plan.WatchdogName)"
            }
            if (-not $registered) { Write-ScheduleLine ''; Write-ScheduleLine '-WhatIf: nothing was registered and no folder was created.' }
            if ($PassThru) { $plan | Add-Member -NotePropertyName Registered -NotePropertyValue $registered -PassThru }
        }
    }
    catch {
        [Console]::Error.WriteLine('ERROR: ' + $_.Exception.Message)
        $tryText = [string]$_.Exception.Data['Try']
        if ($tryText) { [Console]::Error.WriteLine('Try: ' + $tryText) }
        $exitCode = 1
    }
    exit $exitCode
}
