<#
.SYNOPSIS
    Checks that flow triggers of any shape (a string, an object, an array, nothing) never break the apps, flows and Power Pages step.

.DESCRIPTION
    Loads Invoke-PPCSReview.ps1 without a tenant (PPCS_DOTSOURCE), answers every HTTP call with made-up JSON and runs the real check functions. The flow inventory
    returns properties.trigger as a string for most flows, but as an object (operationId, connectorId, connectorDisplayName, operationDisplayName) for flows that a
    Copilot Studio agent starts; Group-Object could not compare those objects, so the whole step ended as "Check failed: apps, flows, Power Pages" (finding 7.4).
      1. Get-TriggerText: strings stay as they are, objects and arrays become readable text, empty values give the default, control characters and very long values are cleaned;
      2. Test-AppsFlowsSites with string, object, array, empty and mixed triggers: no failed step, the other findings are produced and do not depend on the shape,
         the trigger summary reads as expected, and string-only input gives the same summary as before the fix;
      3. a trigger summary that fails costs that one finding (Not verified), not the rest of the step;
      4. Get-FlowRunStats shows a readable Trigger column;
      5. hostile trigger text stays inert in report.html, the CSV files, report.docx and report.pptx.
    It exits with code 1 when anything is wrong. It runs in CI.

.PARAMETER KeepReportPath
    Folder to write the report to (and keep) so you can open it. Without it the files are written to a temporary folder and deleted.

.EXAMPLE
    .\tools\Test-FlowTrigger.ps1
#>
[CmdletBinding()]
param([string]$ScriptPath, [string]$KeepReportPath)

$ErrorActionPreference = 'Stop'
# $PSScriptRoot is not set yet while parameter defaults are evaluated on Windows PowerShell 5.1, so defaults are resolved here.
$toolsDir = if ($PSScriptRoot) { $PSScriptRoot } else { Split-Path -Parent $MyInvocation.MyCommand.Path }
if (-not $ScriptPath) { $ScriptPath = Join-Path (Split-Path -Parent $toolsDir) 'Invoke-PPCSReview.ps1' }
Add-Type -AssemblyName System.IO.Compression
Add-Type -AssemblyName System.IO.Compression.FileSystem

$env:PPCS_DOTSOURCE = '1'
. $ScriptPath
$script:Auth.TenantGuid = '00000000-0000-0000-0000-000000000000'
$script:Auth.User = 'jane.doe@contoso.example'
$script:RunDrift = $false

$failures = New-Object System.Collections.Generic.List[string]
$checks = 0
function Assert-That {
    param([bool]$Condition, [string]$Message)
    $script:checks++
    if (-not $Condition) { $script:failures.Add($Message) }
}

# The two functions that reach the network: every call answers with an empty list.
function Get-AccessTokenFor { param([string]$Resource) 'fake-token' }
function Invoke-WebRequest {
    [CmdletBinding()]
    param([string]$Uri, [string]$Method = 'GET', $Headers, [switch]$UseBasicParsing, $Body, $ContentType)
    [pscustomobject]@{ StatusCode = 200; Content = '{"value":[]}' }
}

function New-Result { param($Rows) [pscustomobject]@{ Ok = $true; Status = 200; Error = $null; Data = @($Rows); Truncated = $false } }
function New-Flow {
    param([string]$Name, $Trigger, [switch]$NoTrigger)
    $p = [ordered]@{ displayName = $Name; environmentId = 'e1'; ownerId = 'o1'; workflowEntityId = "wf-$Name" }
    if (-not $NoTrigger) { $p['trigger'] = $Trigger }
    [pscustomobject]@{ type = 'microsoft.powerautomate/cloudflows'; name = $Name; properties = [pscustomobject]$p }
}
function New-Obj { param([System.Collections.IDictionary]$Fields) $o = [ordered]@{}; foreach ($k in $Fields.Keys) { $o[$k] = $Fields[$k] }; [pscustomobject]$o }
function New-Site {
    [pscustomobject]@{ type = 'microsoft.powerapps/sites'; name = 's1'; properties = [pscustomobject]@{ displayName = 'Portal'; environmentId = 'e1'; siteType = 'Production'; anonymousAccessAllowed = $true; siteUrl = 'https://portal.example' } }
}
function New-App {
    [pscustomobject]@{ type = 'microsoft.powerapps/canvasapps'; name = 'a1'; properties = [pscustomobject]@{ displayName = 'Old app'; environmentId = 'e1'; ownerId = 'o1'; lastModifiedAt = '2020-01-01T00:00:00Z' } }
}
function New-Inv { param($Flows) @{ Envs = (New-Result @()); Apps = (New-Result @((New-App))); Flows = (New-Result $Flows); Agents = (New-Result @()); Sites = (New-Result @((New-Site))); Groups = (New-Result @()); EnvMgmt = (New-Result @()) } }
function Initialize-TestState {
    $script:Findings.Clear(); $script:Limitations.Clear(); $script:ApiLog.Clear(); $script:OwnerNames.Clear(); $script:OwnerUpns.Clear()
    $script:OwnerLookupFailed = $false
    $script:Usage.Clear(); $script:Kpi.Clear(); $script:AgentView = @(); $script:EnvMap = @{}; $script:Inventory = $null
    $script:ExceptionsLoaded = $false; $script:ExceptionRows = @()
    $script:OfficeFiles = [ordered]@{}
}
function Get-OneFinding { param([string]$Id) @($script:Findings | Where-Object { $_.Id -eq $Id })[0] }
# The summary "a=2, b=1" as a sorted list, so a tie between two groups does not matter.
function Get-SummaryKey { param([string]$Text) (@($Text -split ', ' | Sort-Object) -join '|') }
function Get-SnapshotExcept {
    param([string]$Id)
    (@($script:Findings | Where-Object { $_.Id -ne $Id } | ForEach-Object { "$($_.Id)|$($_.Title)|$($_.Status)|$($_.Severity)|$($_.Value)|$($_.Detail)|$($_.Evidence.Count)" }) -join "`n")
}
# Every cell of a CSV text (RFC 4180 quoting); the Jira file repeats a header, so ConvertFrom-Csv cannot read every file.
function Read-CsvCell {
    param([string]$Text)
    $cells = New-Object System.Collections.Generic.List[string]
    $sb = New-Object System.Text.StringBuilder
    $inQuote = $false
    $atStart = $true
    for ($i = 0; $i -lt $Text.Length; $i++) {
        $ch = $Text[$i]
        if ($inQuote) {
            if ($ch -eq '"') { if ($i + 1 -lt $Text.Length -and $Text[$i + 1] -eq '"') { [void]$sb.Append('"'); $i++ } else { $inQuote = $false } }
            else { [void]$sb.Append($ch) }
        }
        elseif ($ch -eq '"' -and $atStart) { $inQuote = $true; $atStart = $false }
        elseif ($ch -eq ',') { $cells.Add($sb.ToString()); [void]$sb.Clear(); $atStart = $true }
        elseif ($ch -eq "`n" -or $ch -eq "`r") { if ($ch -eq "`r" -and $i + 1 -lt $Text.Length -and $Text[$i + 1] -eq "`n") { $i++ }; $cells.Add($sb.ToString()); [void]$sb.Clear(); $atStart = $true }
        else { [void]$sb.Append($ch); $atStart = $false }
    }
    if ($sb.Length -gt 0) { $cells.Add($sb.ToString()) }
    return $cells.ToArray()
}
function Invoke-FlowCheck {
    param($Flows)
    Initialize-TestState
    $threw = $null
    try { [void](Test-AppsFlowsSites -Inv (New-Inv $Flows) -EnvMap @{} -Catalog @{}) } catch { $threw = $_.Exception.Message }
    return $threw
}

$skills = New-Obj @{ operationId = 'RequestSkills'; connectorId = $null; connectorDisplayName = 'Skills (Copilot Studio)'; operationDisplayName = 'When an agent calls the flow' }
$pva = New-Obj @{ operationId = 'RequestVirtualAgent'; connectorId = $null; connectorDisplayName = 'Power Virtual Agents'; operationDisplayName = 'When Power Virtual Agents calls a flow' }
$none = '(built-in/manual/schedule)'

# ---- 1: Get-TriggerText
$long = 'X' * 500
$pair = 'x' * 96 + [char]::ConvertFromUtf32(0x1F600) + 'y' * 10
$unit = @(
    @{ N = 'a string is returned unchanged'; V = 'Request'; E = 'Request' }
    @{ N = 'a string with spaces and punctuation is returned unchanged'; V = ' When a row is added, modified or deleted '; E = ' When a row is added, modified or deleted ' }
    @{ N = 'null gives the default'; V = $null; E = $none; D = $none }
    @{ N = 'null gives an empty text without a default'; V = $null; E = '' }
    @{ N = 'an object uses operationDisplayName'; V = $skills; E = 'When an agent calls the flow' }
    @{ N = 'the second object shape'; V = $pva; E = 'When Power Virtual Agents calls a flow' }
    @{ N = 'an object without a display name uses operationId'; V = (New-Obj ([ordered]@{ operationId = 'RequestSkills'; connectorDisplayName = 'Skills' })); E = 'RequestSkills' }
    @{ N = 'a blank display name is skipped'; V = (New-Obj ([ordered]@{ operationDisplayName = '  '; operationId = 'RequestSkills' })); E = 'RequestSkills' }
    @{ N = 'an object with only connectorDisplayName'; V = (New-Obj @{ connectorDisplayName = 'Skills (Copilot Studio)' }); E = 'Skills (Copilot Studio)' }
    @{ N = 'an object with only connectorId'; V = (New-Obj @{ connectorId = 'shared_office365' }); E = 'shared_office365' }
    @{ N = 'an object with a nested object in a name field skips it'; V = (New-Obj ([ordered]@{ operationDisplayName = (New-Obj @{ x = 1 }); operationId = 'Fallback' })); E = 'Fallback' }
    @{ N = 'an unknown object shape becomes compact JSON'; V = (New-Obj ([ordered]@{ kind = 'Button'; n = 2 })); E = '{"kind":"Button","n":2}' }
    @{ N = 'an empty object gives the default'; V = (New-Obj @{}); E = $none; D = $none }
    @{ N = 'a hashtable works like an object'; V = @{ operationId = 'FromHashtable' }; E = 'FromHashtable' }
    @{ N = 'an empty array gives the default'; V = @(); E = $none; D = $none }
    @{ N = 'an array of strings is joined'; V = @('Request', 'Recurrence'); E = 'Request + Recurrence' }
    @{ N = 'repeated array items are listed once'; V = @('Request', 'Request'); E = 'Request' }
    @{ N = 'an array of objects is joined'; V = @($skills, $pva); E = 'When an agent calls the flow + When Power Virtual Agents calls a flow' }
    @{ N = 'a number is shown as text'; V = 5; E = '5' }
    @{ N = 'a boolean is shown as text'; V = $true; E = 'True' }
    @{ N = 'control characters in an object value become one space'; V = (New-Obj @{ operationDisplayName = "A`r`nB`t" + [char]1 + 'C' + [char]0x7F + 'D' }); E = 'A B C D' }
)
foreach ($u in $unit) {
    $got = if ($u.ContainsKey('D')) { Get-TriggerText $u.V $u.D } else { Get-TriggerText $u.V }
    Assert-That ($got -is [string] -and $got -ceq $u.E) "Get-TriggerText: $($u.N) (expected '$($u.E)', got '$got')."
}
$got = Get-TriggerText (New-Obj @{ operationDisplayName = $long })
Assert-That ($got.Length -le 100 -and $got.EndsWith('...') -and $got.StartsWith('XXXX')) "Get-TriggerText: a very long object value should be cut to 100 characters (length $($got.Length))."
$got = Get-TriggerText (New-Obj @{ operationDisplayName = $pair })
Assert-That ($got -notmatch '[\uD800-\uDBFF](?![\uDC00-\uDFFF])|(?<![\uD800-\uDBFF])[\uDC00-\uDFFF]' -and $got.Length -le 100) 'Get-TriggerText: cutting must not split a surrogate pair.'
Assert-That ((Get-TriggerText $long) -ceq $long) 'Get-TriggerText: a long plain string is returned unchanged, as before the fix.'

# ---- 2: the real step with every shape
$legacy = {
    param($Flows)
    ($Flows | Group-Object { Get-Prop $_ 'properties.trigger' '(built-in/manual/schedule)' } | Sort-Object Count -Descending | Select-Object -First 8 | ForEach-Object { "$($_.Name)=$($_.Count)" }) -join ', '
}
$stringFlows = @((New-Flow 'f1' 'Request'), (New-Flow 'f2' 'Recurrence'), (New-Flow 'f3' 'Request'), (New-Flow 'f4' $null -NoTrigger), (New-Flow 'f5' 'When a row is added, modified or deleted'), (New-Flow 'f6' 'Request'))
$cases = @(
    @{ Name = 'strings'; Flows = $stringFlows; Expect = $null }
    @{ Name = 'the two object shapes'; Flows = @((New-Flow 'f1' $skills), (New-Flow 'f2' $pva), (New-Flow 'f3' $skills), (New-Flow 'f4' 'Request')); Expect = 'When an agent calls the flow=2, When Power Virtual Agents calls a flow=1, Request=1' }
    @{ Name = 'arrays'; Flows = @((New-Flow 'f1' @('Request', 'Recurrence')), (New-Flow 'f2' @('Request', 'Recurrence')), (New-Flow 'f3' @($skills))); Expect = 'Request + Recurrence=2, When an agent calls the flow=1' }
    @{ Name = 'empty values'; Flows = @((New-Flow 'f1' $null), (New-Flow 'f2' $null -NoTrigger), (New-Flow 'f3' @()), (New-Flow 'f4' (New-Obj @{})), (New-Flow 'f5' 'Request')); Expect = "$none=4, Request=1" }
    @{ Name = 'every shape in one list'; Flows = @((New-Flow 'f1' 'Request'), (New-Flow 'f2' $skills), (New-Flow 'f3' $pva), (New-Flow 'f4' @('Request', 'Recurrence')), (New-Flow 'f5' $null -NoTrigger), (New-Flow 'f6' $skills), (New-Flow 'f7' 'Request'), (New-Flow 'f8' (New-Obj @{ kind = 'Button' }))); Expect = $null }
)
foreach ($c in $cases) {
    $threw = Invoke-FlowCheck $c.Flows
    Assert-That (-not $threw) "$($c.Name): Test-AppsFlowsSites should not throw (got: $threw)."
    Assert-That (@($script:Findings | Where-Object { $_.Title -like 'Check failed*' }).Count -eq 0) "$($c.Name): no Check failed finding should be raised."
    foreach ($id in '1.6', '7.4', '17.7', '8.6', '8.1', '8.2', '7.9') {
        Assert-That ($null -ne (Get-OneFinding $id)) "$($c.Name): finding $id should be produced by the step."
    }
    Assert-That (@($script:Findings | Where-Object { $_.Status -eq 'Unavailable' }).Count -eq 0) "$($c.Name): no finding should be Not verified."
    $f = Get-OneFinding '8.2'
    Assert-That ($f -and $f.Status -eq 'Info' -and $f.Title -eq 'Flow trigger distribution (connector-based triggers only)') "$($c.Name): 8.2 should be the Info trigger distribution."
    Assert-That ($f.Value -notmatch '@\{|operationId=|connectorDisplayName=') "$($c.Name): the summary should not show object text (got '$($f.Value)')."
    if ($c.Expect) { Assert-That ((Get-SummaryKey $f.Value) -ceq (Get-SummaryKey $c.Expect)) "$($c.Name): the summary should be '$($c.Expect)' (got '$($f.Value)')." }
    $snap = Get-SnapshotExcept '8.2'
    [void](Invoke-FlowCheck @($c.Flows | ForEach-Object { New-Flow $_.name 'Request' }))
    Assert-That ($snap -ceq (Get-SnapshotExcept '8.2')) "$($c.Name): every other finding should be the same as for the same flows with plain string triggers."
}
[void](Invoke-FlowCheck $stringFlows)
Assert-That ((Get-OneFinding '8.2').Value -ceq (& $legacy $stringFlows)) "Strings: the summary should be exactly what the step produced before the fix (expected '$(& $legacy $stringFlows)', got '$((Get-OneFinding '8.2').Value)')."

# ---- 3: a failing trigger summary costs that finding only
$realTriggerText = ${function:Get-TriggerText}
function Get-TriggerText { throw 'trigger summary failed' }
try { $threw = Invoke-FlowCheck $stringFlows }
finally { ${function:Get-TriggerText} = $realTriggerText }
Assert-That (-not $threw) "A failing trigger summary should not end the step (got: $threw)."
$f = Get-OneFinding '8.2'
Assert-That ($f -and $f.Status -eq 'Unavailable' -and $f.Detail -like '*could not be summarized*trigger summary failed*') '8.2 should be Not verified, with the reason, when the summary fails.'
foreach ($id in '1.6', '7.4', '17.7', '8.6', '8.1', '7.9') { Assert-That ($null -ne (Get-OneFinding $id)) "A failing trigger summary: finding $id (before or after 8.2) should still be produced." }
Assert-That (@($script:Findings | Where-Object { $_.Title -like 'Check failed*' }).Count -eq 0) 'A failing trigger summary should not raise a Check failed finding.'

# ---- 4: the Trigger column of the flow run sample
$env1 = [pscustomobject]@{ Id = 'e1'; Name = 'Contoso Prod'; Type = 'Production'; DataverseId = 'dv1'; Url = ''; Apps = 0; Flows = 0; Agents = 0; Sites = 0 }
$statFlows = @((New-Flow 'f1' $skills), (New-Flow 'f2' $pva), (New-Flow 'f3' 'Request'), (New-Flow 'f4' @('Request', 'Recurrence')), (New-Flow 'f5' $null -NoTrigger))
Initialize-TestState
$fr = Get-FlowRunStats -Inv (New-Inv $statFlows) -EnvMap @{ 'e1' = $env1 }
$byFlow = @{}
foreach ($s in @($fr.Stats)) { $byFlow[$s.Flow] = $s.Trigger }
Assert-That ($fr.Stats.Count -eq 5) "Get-FlowRunStats should sample all five flows (got $($fr.Stats.Count))."
Assert-That ($byFlow['f1'] -ceq 'When an agent calls the flow' -and $byFlow['f2'] -ceq 'When Power Virtual Agents calls a flow') 'The Trigger column should show the operation name of an object trigger.'
Assert-That ($byFlow['f3'] -ceq 'Request') 'The Trigger column should show a string trigger as it is.'
Assert-That ($byFlow['f4'] -ceq 'Request + Recurrence') 'The Trigger column should join an array trigger.'
Assert-That ($byFlow['f5'] -ceq '') 'The Trigger column should stay empty when the flow has no trigger value.'
Assert-That (@($fr.Stats | Where-Object { $_.Trigger -match '@\{' }).Count -eq 0) 'The Trigger column should never show object text.'

# ---- 5: hostile trigger text stays inert
$evil = [ordered]@{
    Script = '<script>window.__pwn=1</script>'
    Img = '<img src=x onerror=window.__pwn=2>'
    Quote = "x' onmouseover='window.__pwn=4' y='"
    Svg = '<svg/onload=window.__pwn=7>'
    Formula = "=cmd|' /C calc'!A0"
    Word = '</w:t></w:r><w:r><w:t>INJECTW</w:t></w:r>'
    Slide = '</a:t></a:r><a:r><a:t>INJECTA</a:t></a:r>'
    Control = "Line1`r`nLine2`t" + [char]1 + [char]0x0B + [char]0x1F + 'end'
    Emoji = 'Smile ' + [char]::ConvertFromUtf32(0x1F600) + ' done'
    Lone = 'Lone ' + [char]0xD800 + ' high and ' + [char]0xDC00 + ' low'
    Bidi = 'abc' + [char]0x202E + 'cba'
    Long = ('LONGTEXT' * 100)
}
$hostile = @()
$n = 0
foreach ($k in $evil.Keys) {
    $n++
    $hostile += (New-Flow "h$n-str" $evil[$k])
    $hostile += (New-Flow "h$n-obj" (New-Obj @{ operationId = 'Op'; operationDisplayName = $evil[$k] }))
    $hostile += (New-Flow "h$n-id" (New-Obj @{ operationId = $evil[$k] }))
    $hostile += (New-Flow "h$n-other" (New-Obj @{ note = $evil[$k] }))
}
$hostile += (New-Flow 'h-array' @($evil['Script'], $evil['Img'], $skills))
$hostile += (New-Flow 'h-name' $skills)
# The summary lists the eight biggest groups, so these keep the hostile text in it whatever the order of equal groups.
1..4 | ForEach-Object { $hostile += (New-Flow "h-top-$_" $evil['Script']) }
1..3 | ForEach-Object { $hostile += (New-Flow "h-top2-$_" (New-Obj @{ operationDisplayName = $evil['Img'] })) }

$root = if ($KeepReportPath) { $KeepReportPath } else { Join-Path ([System.IO.Path]::GetTempPath()) ('ppcs-trigger-' + [guid]::NewGuid().ToString('N')) }
New-Item -ItemType Directory -Force -Path $root | Out-Null
$BaselinePath = ''
$ExceptionsPath = 'exceptions.csv'
try {
    $threw = Invoke-FlowCheck $hostile
    Assert-That (-not $threw) "Hostile triggers: Test-AppsFlowsSites should not throw (got: $threw)."
    $f = Get-OneFinding '8.2'
    Assert-That ($f -and $f.Status -eq 'Info') 'Hostile triggers: 8.2 should be produced.'
    Assert-That ((Get-TriggerText (New-Obj @{ operationDisplayName = $evil['Control'] })) -notmatch '[\x00-\x1F\x7F]') 'Hostile triggers: object values should hold no control character.'
    Assert-That ((Get-TriggerText (New-Obj @{ operationDisplayName = $evil['Long'] })).Length -le 100) 'Hostile triggers: a long object value should be cut.'

    $fr = Get-FlowRunStats -Inv (New-Inv $hostile) -EnvMap @{ 'e1' = $env1 }
    $topF = @($fr.Stats | Select-Object Flow, Environment, Owner, Trigger, Runs, Failed, LastRun, LastModified)
    Add-UsageList 'TopFlows' 'Flows with the most runs' 'Source: flow runs API.' $topF -Metric 'Runs' -Group 'top'
    Add-Finding -Id '18.4' -Title 'Most-run flows' -Status Info -Severity 'High' -Value "Sample of $($topF.Count)" -Evidence $topF
    $script:EnvMap = @{ 'e1' = $env1 }
    $script:Format = @('All')
    $dir = Join-Path $root 'hostile'
    $html = Write-Report -Dir $dir -Started ([datetime]'2026-12-04T15:00:00')
    Assert-That ($html -and (Test-Path -LiteralPath $html)) 'Hostile triggers: report.html should be written.'
    foreach ($name in 'report.docx', 'report.pptx', 'findings.csv', 'findings.json') { Assert-That (Test-Path -LiteralPath (Join-Path $dir $name)) "Hostile triggers: $name should be written." }

    # HTML: shown as text, never as markup.
    foreach ($file in 'report.html', 'executive-overview.html') {
        $p = Join-Path $dir $file
        if (-not (Test-Path -LiteralPath $p)) { continue }
        $text = [System.IO.File]::ReadAllText($p)
        foreach ($k in 'Script', 'Img', 'Svg', 'Quote') { Assert-That (-not $text.Contains($evil[$k])) "$file`: the raw $k trigger text should not appear." }
        Assert-That ($text -notmatch '(?i)<script[^>]*>\s*window\.__pwn' -and $text -notmatch '(?i)<img\s' -and $text -notmatch '(?i)<svg/') "$file`: no hostile element should be created from a trigger."
        $tags = @([regex]::Matches($text, '<[A-Za-z][^>]*>') | ForEach-Object { $_.Value })
        Assert-That (@($tags | Where-Object { $_ -match '(?i)\son[a-z]+\s*=' }).Count -eq 0) "$file`: no tag should carry an event handler attribute."
    }
    $htmlText = [System.IO.File]::ReadAllText($html)
    Assert-That ($htmlText.Contains('&lt;script&gt;window.__pwn=1&lt;/script&gt;')) 'The hostile trigger should be shown, encoded, in report.html.'
    Assert-That ($htmlText.Contains('When an agent calls the flow')) 'The object trigger should read as its operation name in report.html.'

    # CSV: no cell may start a formula.
    $csvs = @(Get-ChildItem -LiteralPath $dir -Filter '*.csv' -Recurse)
    $prefixed = 0
    foreach ($csv in $csvs) {
        foreach ($v in @(Read-CsvCell ([System.IO.File]::ReadAllText($csv.FullName)))) {
            if ($v -match '^[=+\-@\t\r]' -and $v -notmatch '^-?\d+(\.\d+)?$') { $script:failures.Add("$($csv.Name): a cell starts a formula: $($v.Substring(0, [Math]::Min(20, $v.Length)))") }
            if ($v.StartsWith("'=")) { $prefixed++ }
        }
    }
    $script:checks++
    Assert-That ($prefixed -gt 0) 'A trigger that starts with = should be written to the CSV files with the apostrophe prefix.'

    # Word and PowerPoint: well-formed, escaped, no control character or lone surrogate, no injected run.
    foreach ($kind in 'docx', 'pptx') {
        $zip = [System.IO.Compression.ZipFile]::OpenRead((Join-Path $dir "report.$kind"))
        $all = New-Object System.Text.StringBuilder
        try {
            foreach ($e in $zip.Entries) {
                if ($e.FullName -notmatch '\.(xml|rels)$') { continue }
                $reader = New-Object System.IO.StreamReader($e.Open(), (New-Object System.Text.UTF8Encoding($false)))
                $xml = $reader.ReadToEnd(); $reader.Dispose()
                $settings = New-Object System.Xml.XmlReaderSettings
                $settings.DtdProcessing = [System.Xml.DtdProcessing]::Prohibit
                $settings.XmlResolver = $null
                $xr = [System.Xml.XmlReader]::Create((New-Object System.IO.StringReader($xml)), $settings)
                $ok = $true
                try { while ($xr.Read()) { } } catch { $ok = $false } finally { $xr.Dispose() }
                Assert-That $ok "report.$kind`: $($e.FullName) should be well-formed XML."
                [void]$all.Append($xml).Append("`n")
            }
        }
        finally { $zip.Dispose() }
        $text = $all.ToString()
        Assert-That ($text -notmatch '<script|</script') "report.$kind`: markup from a trigger should be escaped."
        Assert-That ($text -notmatch '[\x00-\x08\x0B\x0C\x0E-\x1F]') "report.$kind`: no control character should be written."
        Assert-That ($text -notmatch '[\uD800-\uDBFF](?![\uDC00-\uDFFF])|(?<![\uD800-\uDBFF])[\uDC00-\uDFFF]') "report.$kind`: no lone surrogate should be written."
        Assert-That ($text -notmatch 'INJECTW</w:t>|INJECTA</a:t>|<w:t>INJECT|<a:t>INJECT') "report.$kind`: closing tags from a trigger should not end a text run."
        Assert-That ($text -notmatch '(?i)<instrText[^>]*>[^<]*(cmd|calc)') "report.$kind`: a trigger should never become a field instruction."
        if ($kind -eq 'docx') { Assert-That ($text -match '__pwn') 'report.docx: the hostile trigger text should reach the file, as escaped text.' }
    }
}
finally { if (-not $KeepReportPath -and (Test-Path -LiteralPath $root)) { Remove-Item -LiteralPath $root -Recurse -Force } }

"Ran $checks checks."
if ($failures.Count) {
    $failures | ForEach-Object { Write-Warning $_ }
    exit 1
}
'The flow trigger checks passed.'
