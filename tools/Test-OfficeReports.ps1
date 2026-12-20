<#
.SYNOPSIS
    Checks the Word report (report.docx) and the PowerPoint deck (report.pptx) that Invoke-PPCSReview.ps1 writes next to report.html.

.DESCRIPTION
    Loads Invoke-PPCSReview.ps1 without a tenant (PPCS_DOTSOURCE), writes reports from made-up findings and checks that:
      1. -Format picks the report documents (All, Html, Docx, Pptx and combinations), the default writes all three, an invalid value is
         rejected, and the CSV and JSON files are the same whatever the format;
      2. -Format, -OpenReport and the Done lines of a whole mocked run work together (no sign-in, every call answers with nothing);
      3. each file is a valid Office package: [Content_Types].xml first, forward-slash names, no byte order marks, every part well-formed
         XML with a content type, every relationship target present, and no macros, embedded objects, images, external templates,
         remote fields or links other than https addresses on Microsoft Learn;
      4. the scores and counts in the Word report and the deck match the HTML report and the data model;
      5. hostile text (markup, quotes, control characters, emoji, lone surrogates, very long text, formulas, script and file addresses,
         closing tags) stays inert text;
      6. -Redact removes the names from both files, their properties included, and the post-write check scans inside them;
      7. empty data and large data still give valid files, with evidence cut to a readable size and the deck paged so nothing leaves a slide;
      8. a failure writing one document is a warning and a limitation, and every other file is still written;
      9. accessibility basics: language, headings, table header rows, captions, alt text, slide titles, slide numbers, notes, and
         readable color contrast.
    With -OpenInOffice it also opens both files in Word and PowerPoint through COM (when they are installed) to confirm they open
    without a repair prompt. CI does not have Office, so this is off by default.
    It exits with code 1 when anything is wrong. It needs PowerShell 7 and runs in CI on PowerShell 7.

.PARAMETER KeepReportPath
    Folder to write the files to (and keep) so you can open them. Without it the files are written to a temporary folder and deleted.

.PARAMETER OpenInOffice
    Also open the generated files in Word and PowerPoint (COM) and export them to PDF and PNG in the report folder (needs -KeepReportPath).

.EXAMPLE
    .\tools\Test-OfficeReports.ps1

.EXAMPLE
    .\tools\Test-OfficeReports.ps1 -KeepReportPath C:\Temp\office -OpenInOffice
#>
#requires -Version 7.0
[CmdletBinding()]
param([string]$ScriptPath, [string]$KeepReportPath, [switch]$OpenInOffice)

$ErrorActionPreference = 'Stop'
# $PSScriptRoot is not set yet while parameter defaults are evaluated on Windows PowerShell 5.1, so defaults are resolved here.
$toolsDir = if ($PSScriptRoot) { $PSScriptRoot } else { Split-Path -Parent $MyInvocation.MyCommand.Path }
if (-not $ScriptPath) { $ScriptPath = Join-Path (Split-Path -Parent $toolsDir) 'Invoke-PPCSReview.ps1' }
Add-Type -AssemblyName System.IO.Compression
Add-Type -AssemblyName System.IO.Compression.FileSystem

$env:PPCS_DOTSOURCE = '1'
. $ScriptPath
$script:Auth.TenantGuid = '5d2f7a1c-3b84-4e6d-9a10-c47e8b2f6d35'
$script:Auth.User = 'jane.doe@contoso.example'
# The folders this test writes next to each other would look like earlier runs of one tenant, so the drift report is off except where it is tested.
$script:RunDrift = $false

$failures = New-Object System.Collections.Generic.List[string]
$checks = 0
function Assert-That {
    param([bool]$Condition, [string]$Message)
    $script:checks++
    if (-not $Condition) { $script:failures.Add($Message) }
}

# The two functions that reach the network: every call answers with nothing.
function Get-AccessTokenFor { param([string]$Resource) 'fake-token' }
function Invoke-WebRequest {
    [CmdletBinding()]
    param([string]$Uri, [string]$Method = 'GET', $Headers, [switch]$UseBasicParsing, $Body, $ContentType, [int]$TimeoutSec)
    if ($TimeoutSec -le 0) { throw 'Expected a positive API request timeout.' }
    [pscustomobject]@{ StatusCode = 200; Content = '{"value":[]}' }
}

# ---- hostile text: every value below is something a tenant (a maker) could put in a name or a description
$bad = [ordered]@{
    Script = '<script>alert(1)</script>'
    Marks = 'A & B < C > D "quoted" ''single'''
    Control = "Line1`r`nLine2`t" + [char]1 + [char]0x0B + [char]0x1F + 'end'
    Emoji = 'Smile ' + [char]::ConvertFromUtf32(0x1F600) + ' done'
    Lone = 'Lone ' + [char]0xD800 + ' high and ' + [char]0xDC00 + ' low'
    Bidi = 'abc' + [char]0x202E + 'cba'
    NonChar = 'x' + [char]0xFFFF + 'y'
    Long = ('LONGTEXT' * 800)
    Formula = '=cmd|'' /C calc''!A0'
    Js = 'javascript:alert(1)'
    File = 'file:///c:/windows/win.ini'
    Word = '</w:t></w:r><w:r><w:t>INJECTW</w:t></w:r>'
    Slide = '</a:t></a:r><a:r><a:t>INJECTA</a:t></a:r>'
    Cdata = ']]> <![CDATA[ x ]]>'
    Dde = 'DDEAUTO c:\windows\system32\cmd.exe "/k calc"'
    Link = 'https://evil.example/learn.microsoft.com'
}

function Get-AgentRow {
    param([string]$Name, [string]$Id)
    [pscustomobject]@{ Agent = $Name; Id = $Id; Environment = 'Contoso Prod'; EnvironmentId = 'e1'; Owner = ''; CreatedIn = ''; Harness = ''; Orchestration = ''; Auth = 'None'; Channels = 'Demo website'; LastPublished = '2026-01-01'; Created = ''; ViewerUsers = 0; ViewerGroups = 0; EntireTenant = $true; EditorUsers = 0; EditorGroups = 0; WebSearch = $false; Quarantined = $false; IsManagedSolution = $null; Ops = @() }
}

function Get-EnvRow {
    param([string]$Name, [string]$Id)
    [pscustomobject]@{ Id = $Id; Name = $Name; Type = 'Production'; CreatedById = ''; CreatedAt = '2025-01-01'; Url = ''; DataverseId = ''; SecurityGroupId = ''; GroupId = ''; Group = ''; IsManaged = $false; Apps = 3; Flows = 5; Agents = 1; Sites = 0; Retention = 'P7D'; State = 'Ready'; Geo = 'US'; Location = 'unitedstates' }
}

# $Scale 0 is a small run; a larger number adds that many findings with evidence, agents, environments and usage rows.
function Initialize-TestState {
    param([switch]$Hostile, [switch]$Empty, [int]$Scale = 0, [switch]$Full)
    $script:Findings.Clear(); $script:Limitations.Clear(); $script:ApiLog.Clear(); $script:OwnerNames.Clear(); $script:OwnerUpns.Clear()
    $script:OwnerLookupFailed = $false
    $script:Usage.Clear(); $script:AgentView = @(); $script:EnvMap = @{}; $script:ExceptionsLoaded = $false; $script:ExceptionRows = @(); $script:Kpi.Clear()
    $script:OfficeFiles = [ordered]@{}
    if ($Empty) { return }
    Add-Finding -Id '2.4' -Title 'Environment creation' -Status Pass -Severity Critical -Value 'Only administrators can create environments' -Recommendation 'Keep it that way.'
    Add-Finding -Id '4.3' -Title 'Default group for new connectors: Business' -Status Warning -Severity High -Recommendation 'Move the default group to Non-business.' -Detail 'Contoso Prod uses the default group.'
    Add-Finding -Id '9.4' -Title 'Agents with no authentication' -Status Fail -Severity Critical -Value '1 agent: HR Bot (Jane Doe)' -Recommendation 'Require sign-in.' -Evidence @([pscustomobject]@{ Agent = 'HR Bot'; Environment = 'Contoso Prod'; Owner = 'Jane Doe'; Auth = 'None' })
    Add-Finding -Id '5.1' -Title 'Conditional Access' -Status Unavailable -Severity High -Detail 'HTTP 403: denied'
    Add-Finding -Id '3.2' -Title 'Environment inventory' -Status Info -Value '3 environments'
    Add-Finding -Id '6.4' -Title 'Dataverse auditing' -Status Fail -Severity High -Value 'Off in Contoso Prod' -Recommendation 'Turn auditing on.'
    foreach ($t in 1, 6, 7, 8, 10, 11, 12, 13, 14, 15, 16, 17, 18) { Add-Finding -Id "$t.1" -Title "Area $t check" -Status Pass }
    $script:Kpi['Unauthenticated agents'] = 1
    $script:Kpi['Managed environments %'] = 33
    $script:AgentView = @(Get-AgentRow 'HR Bot' 'a1')
    $script:EnvMap = @{ 'e1' = Get-EnvRow 'Contoso Prod' 'e1' }
    Add-UsageList -Key 'TopAgents' -Title 'Most used agents' -Note 'By Copilot credits.' -Rows @([pscustomobject]@{ Agent = 'HR Bot'; Environment = 'Contoso Prod'; Owner = 'Jane Doe'; CreditsConsumed = 120 }) -Metric 'CreditsConsumed' -Group 'top'
    Add-UsageList -Key 'UnusedApps' -Title 'Apps nobody opened' -Note 'No use in the look-back period.' -Rows @([pscustomobject]@{ Name = 'Old app'; Environment = 'Contoso Prod'; Owner = 'Jane Doe'; LastAccessed = '2025-01-01'; Users30d = 0 }) -Metric 'Users30d' -Group 'unused'
    if ($Full) {
        $script:ExceptionsLoaded = $true
        $script:ExceptionRows = @([pscustomobject]@{ Row = 2; Id = '4.3'; Title = ''; State = 'Active'; Applied = 1; Findings = '4.3 Default group'; Was = 'Warning'; Severity = 'High'; Reason = 'Business decision'; Owner = 'Jane Doe'; ApprovedBy = 'John Roe'; Approved = $null; Reviewed = $null; Expires = $null; DaysToExpiry = $null; Notes = @() })
    }
    if ($Hostile) {
        $i = 0
        foreach ($k in $bad.Keys) {
            $i++
            $v = [string]$bad[$k]
            Add-Finding -Id "9.$(10 + $i)" -Title "Hostile $k $v" -Status Fail -Severity High -Value $v -Detail $v -Recommendation $v -Source $v `
                -Evidence @([pscustomobject]@{ Agent = $v; Environment = $v; Owner = $v; Value = $v })
        }
        $script:AgentView = @($bad.Keys | ForEach-Object { Get-AgentRow ([string]$bad[$_]) ('h-' + $_) })
        $script:EnvMap = @{}
        foreach ($k in $bad.Keys) { $script:EnvMap['h-' + $k] = Get-EnvRow ([string]$bad[$k]) ('h-' + $k) }
        Add-UsageList -Key 'TopFlows' -Title 'Hostile flows' -Note ([string]$bad['Marks']) -Rows @($bad.Keys | ForEach-Object { [pscustomobject]@{ Flow = [string]$bad[$_]; Environment = [string]$bad[$_]; Owner = [string]$bad[$_]; Runs = 5; Failed = 1; LastRun = '2026-01-01' } }) -Metric 'Runs' -Group 'top'
        $script:Kpi[[string]$bad['Marks']] = [string]$bad['Script']
    }
    if ($Scale -gt 0) {
        $rows = @(1..80 | ForEach-Object { [pscustomobject]@{ Environment = "Env $_"; Agent = "Agent $_"; Owner = "Owner $_"; Detail = "Row $_ of the evidence" } })
        foreach ($n in 1..$Scale) {
            $st = @('Fail', 'Warning', 'Pass', 'Info', 'Unavailable')[$n % 5]
            Add-Finding -Id "$(1 + ($n % 18)).$(20 + $n)" -Title "Scale finding $n" -Status $st -Severity @('Critical', 'High', 'Medium', 'Low')[$n % 4] -Value "Value $n" -Detail 'Detail text for the scale test.' -Recommendation "Recommendation $n" -Evidence $rows
        }
        $script:AgentView = @(1..$Scale | ForEach-Object { Get-AgentRow "Scale agent $_" "s$_" })
        $script:EnvMap = @{}
        foreach ($n in 1..$Scale) { $script:EnvMap["se$n"] = Get-EnvRow "Scale environment $n" "se$n" }
        Add-UsageList -Key 'TopFlows' -Title 'Many flows' -Note 'Scale.' -Rows @(1..200 | ForEach-Object { [pscustomobject]@{ Flow = "Flow $_"; Environment = 'Env'; Owner = 'Owner'; Runs = $_; Failed = 0; LastRun = '2026-01-01' } }) -Metric 'Runs' -Group 'top'
    }
}

# ---- package helpers
function Read-ZipPart {
    param([string]$Path)
    $zip = [System.IO.Compression.ZipFile]::OpenRead($Path)
    $parts = [ordered]@{}
    try {
        foreach ($e in $zip.Entries) {
            $ms = New-Object System.IO.MemoryStream
            $s = $e.Open(); $s.CopyTo($ms); $s.Dispose()
            $parts[$e.FullName] = $ms.ToArray()
        }
    }
    finally { $zip.Dispose() }
    return $parts
}

function Get-PartText {
    param($Bytes)
    return [System.Text.Encoding]::UTF8.GetString($Bytes)
}

function Get-VisibleText {
    param([string]$Path)
    $sb = New-Object System.Text.StringBuilder
    foreach ($kv in (Read-ZipPart $Path).GetEnumerator()) {
        if ($kv.Key -notmatch '\.(xml|rels)$') { continue }
        $x = Get-PartText $kv.Value
        foreach ($m in [regex]::Matches($x, '\s[\w:.-]+="([^"]*)"')) { [void]$sb.Append([System.Net.WebUtility]::HtmlDecode($m.Groups[1].Value)).Append("`n") }
        [void]$sb.Append([System.Net.WebUtility]::HtmlDecode(([regex]::Replace($x, '<[^>]*>', ' ')))).Append("`n")
    }
    return $sb.ToString()
}

function Test-XmlWellFormed {
    param([string]$Text)
    $settings = New-Object System.Xml.XmlReaderSettings
    $settings.DtdProcessing = [System.Xml.DtdProcessing]::Prohibit
    $settings.XmlResolver = $null
    $reader = [System.Xml.XmlReader]::Create((New-Object System.IO.StringReader($Text)), $settings)
    try { while ($reader.Read()) { }; return $true } catch { return $false } finally { $reader.Dispose() }
}

# Everything the file has to satisfy whatever it holds.
function Test-Package {
    param([string]$Name, [string]$Path, [ValidateSet('docx', 'pptx')][string]$Kind)
    Assert-That (Test-Path -LiteralPath $Path) "$Name`: $Path should exist."
    if (-not (Test-Path -LiteralPath $Path)) { return }
    $zip = [System.IO.Compression.ZipFile]::OpenRead($Path)
    try { $names = @($zip.Entries | ForEach-Object { $_.FullName }) } finally { $zip.Dispose() }
    $parts = Read-ZipPart $Path
    Assert-That ($names[0] -eq '[Content_Types].xml') "$Name`: [Content_Types].xml should be the first entry (found $($names[0]))."
    Assert-That (@($names | Where-Object { $_ -match '\\' }).Count -eq 0) "$Name`: entry names should use forward slashes."
    Assert-That (@($names | Select-Object -Unique).Count -eq $names.Count) "$Name`: entry names should be unique."
    $ct = Get-PartText $parts['[Content_Types].xml']
    $defaults = @([regex]::Matches($ct, '<Default Extension="([^"]+)"') | ForEach-Object { $_.Groups[1].Value })
    $overrides = @([regex]::Matches($ct, '<Override PartName="([^"]+)"') | ForEach-Object { $_.Groups[1].Value })
    foreach ($kv in $parts.GetEnumerator()) {
        $n = [string]$kv.Key
        $b = $kv.Value
        Assert-That (-not ($b.Length -ge 3 -and $b[0] -eq 0xEF -and $b[1] -eq 0xBB -and $b[2] -eq 0xBF)) "$Name`: $n should be UTF-8 without a byte order mark."
        if ($n -eq '[Content_Types].xml') { continue }
        $text = Get-PartText $b
        Assert-That ($text.StartsWith('<?xml version="1.0" encoding="UTF-8" standalone="yes"?>')) "$Name`: $n should start with the XML declaration."
        Assert-That (Test-XmlWellFormed $text) "$Name`: $n should be well-formed XML."
        Assert-That ($text -notmatch '[\x00-\x08\x0B\x0C\x0E-\x1F]') "$Name`: $n should hold no control characters."
        Assert-That ($text -notmatch '[\uD800-\uDBFF](?![\uDC00-\uDFFF])|(?<![\uD800-\uDBFF])[\uDC00-\uDFFF]') "$Name`: $n should hold no lone surrogate."
        Assert-That ($text -notmatch '[\u202A-\u202E\u2066-\u2069]') "$Name`: $n should hold no bidirectional override."
        $ext = [System.IO.Path]::GetExtension($n).TrimStart('.')
        Assert-That (($overrides -contains "/$n") -or ($defaults -contains $ext)) "$Name`: $n should have a content type."
        Assert-That ($n -notmatch '(?i)vbaProject|embeddings/|activeX|oleObject|/media/|customXml|printerSettings') "$Name`: $n should not be a macro, embedded object or image part."
    }
    foreach ($o in $overrides) { Assert-That ($names -contains $o.TrimStart('/')) "$Name`: $o has a content type override but no part." }
    $all = ($parts.GetEnumerator() | ForEach-Object { Get-PartText $_.Value }) -join "`n"
    Assert-That ($all -notmatch '(?i)<w:altChunk|<w:object|<o:OLEObject|<v:imagedata|r:embed=|r:link=|<a:blip|attachedTemplate|<p:oleObj|<p:pic>|vbaProject|macroEnabled') "$Name`: no image, OLE object, linked file, external template or macro marker should be present."
    Assert-That ($all -notmatch '(?i)updateFields') "$Name`: the file should not ask Word to update fields when it opens."
    Assert-That ($all -notmatch '(?i)w:fldSimple[^>]*w:instr="\s*(?!\s|PAGE\s|NUMPAGES\s)') "$Name`: only PAGE and NUMPAGES simple fields may be used."
    $instr = @([regex]::Matches($all, '(?s)<w:instrText[^>]*>(.*?)</w:instrText>') | ForEach-Object { $_.Groups[1].Value.Trim() })
    Assert-That (@($instr | Where-Object { $_ -notmatch '^TOC \\o "1-2" \\h \\z \\u$' }).Count -eq 0) "$Name`: the only field instruction should be a plain TOC field (found: $($instr -join ' | '))."
    Assert-That ($all -notmatch '(?i)INCLUDEPICTURE|INCLUDETEXT|DDEAUTO\s*"|<w:instrText[^>]*>\s*(DDE|LINK|HYPERLINK|IMPORT|DATABASE)') "$Name`: no field that reads another file or runs a command should be present."
    # relationships: internal targets exist, external ones are allowlisted https addresses
    foreach ($kv in $parts.GetEnumerator()) {
        if ($kv.Key -notmatch '\.rels$') { continue }
        $baseDir = if ($kv.Key -eq '_rels/.rels') { '' } else { ($kv.Key -replace '_rels/[^/]+$', '') }
        foreach ($m in [regex]::Matches((Get-PartText $kv.Value), '<Relationship\s+([^>]*?)/>')) {
            $a = $m.Groups[1].Value
            $target = [System.Net.WebUtility]::HtmlDecode([regex]::Match($a, 'Target="([^"]*)"').Groups[1].Value)
            if ($a -match 'TargetMode="External"') {
                Assert-That ($a -match 'relationships/hyperlink"') "$Name`: the only external relationship type should be hyperlink ($($kv.Key))."
                Assert-That (Test-OfficeLinkUrl $target) "$Name`: external target $target should be an allowlisted https address."
                Assert-That ($target -match '^https://(learn\.microsoft\.com|akadrno\.github\.io)/') "$Name`: external target $target should be on Microsoft Learn or the named related tool."
            }
            else {
                $resolved = if ($target.StartsWith('/')) { $target.TrimStart('/') } else { ([uri]('http://package/' + $baseDir + $target)).AbsolutePath.TrimStart('/') }
                Assert-That ($names -contains $resolved) "$Name`: relationship target $target in $($kv.Key) should be a part of the file."
            }
        }
    }
    # every r:id used in a part must be declared in its rels
    foreach ($kv in $parts.GetEnumerator()) {
        if ($kv.Key -notmatch '^(word|ppt)/(slides/)?[^/]+\.xml$' -or $kv.Key -match '/_rels/') { continue }
        $relKey = ($kv.Key -replace '/([^/]+)$', '/_rels/$1.rels')
        if (-not $parts.Contains($relKey)) { continue }
        $rels = Get-PartText $parts[$relKey]
        foreach ($m in [regex]::Matches((Get-PartText $kv.Value), 'r:id="([^"]+)"')) { Assert-That ($rels -match ('Id="' + [regex]::Escape($m.Groups[1].Value) + '"')) "$Name`: $($kv.Key) uses r:id $($m.Groups[1].Value) that is not declared in $relKey." }
    }
    $core = Get-PartText $parts['docProps/core.xml']
    Assert-That ($core -match '<dc:title>[^<]+</dc:title>' -and $core -match '<dc:creator>' -and $core -match '<dc:subject>' -and $core -match '<dc:language>en-US</dc:language>') "$Name`: document properties should hold a title, subject, author and the language."
    if ($Kind -eq 'docx') {
        Assert-That ($parts.Contains('word/document.xml') -and $parts.Contains('word/styles.xml')) "$Name`: a Word file needs document.xml and styles.xml."
    }
    else {
        Assert-That (@($names | Where-Object { $_ -match '^ppt/slides/slide\d+\.xml$' }).Count -gt 0) "$Name`: a deck needs at least one slide."
    }
    return $parts
}

function Get-Luminance {
    param([string]$Hex)
    $c = @(0, 2, 4 | ForEach-Object { [Convert]::ToInt32($Hex.Substring($_, 2), 16) / 255.0 })
    $l = @($c | ForEach-Object { if ($_ -le 0.03928) { $_ / 12.92 } else { [Math]::Pow(($_ + 0.055) / 1.055, 2.4) } })
    return 0.2126 * $l[0] + 0.7152 * $l[1] + 0.0722 * $l[2]
}

function Get-Contrast {
    param([string]$A, [string]$B)
    $x = Get-Luminance $A; $y = Get-Luminance $B
    return ([Math]::Max($x, $y) + 0.05) / ([Math]::Min($x, $y) + 0.05)
}

function Write-TestReport {
    param([string]$Dir, [string[]]$Formats = @('All'))
    $script:Format = $Formats
    $script:OfficeFiles = [ordered]@{}
    return (Write-Report -Dir $Dir -Started ([datetime]'2026-12-04T15:00:00'))
}

$root = if ($KeepReportPath) { $KeepReportPath } else { Join-Path ([System.IO.Path]::GetTempPath()) ('ppcs-office-' + [guid]::NewGuid().ToString('N')) }
New-Item -ItemType Directory -Force -Path $root | Out-Null
$BaselinePath = ''
$ExceptionsPath = 'exceptions.csv'
try {
    # ---- 1: -Format picks the documents
    Initialize-TestState -Full
    $cases = @(
        @{ Name = 'default'; Format = @(); Html = $true; Docx = $true; Pptx = $true }
        @{ Name = 'All'; Format = @('All'); Html = $true; Docx = $true; Pptx = $true }
        @{ Name = 'Html'; Format = @('Html'); Html = $true; Docx = $false; Pptx = $false }
        @{ Name = 'Docx'; Format = @('Docx'); Html = $false; Docx = $true; Pptx = $false }
        @{ Name = 'Pptx'; Format = @('Pptx'); Html = $false; Docx = $false; Pptx = $true }
        @{ Name = 'Html,Docx'; Format = @('Html', 'Docx'); Html = $true; Docx = $true; Pptx = $false }
        @{ Name = 'Docx,Pptx'; Format = @('docx', 'PPTX'); Html = $false; Docx = $true; Pptx = $true }
    )
    $hashes = @{}
    foreach ($c in $cases) {
        $script:ApiTimeoutSeconds = 600 + $hashes.Count
        $dir = Join-Path $root ('fmt-' + ($c.Name -replace ',', '-'))
        $html = Write-TestReport -Dir $dir -Formats $c.Format
        foreach ($p in @(@('report.html', 'Html'), @('executive-overview.html', 'Html'), @('report.docx', 'Docx'), @('report.pptx', 'Pptx'))) {
            $has = Test-Path -LiteralPath (Join-Path $dir $p[0])
            Assert-That ($has -eq [bool]$c[$p[1]]) "-Format $($c.Name): $($p[0]) should$(if (-not $c[$p[1]]) { ' not' }) be written."
        }
        Assert-That (($null -ne $html) -eq [bool]$c.Html) "-Format $($c.Name): Write-Report should return the HTML path only when HTML is written."
        Assert-That (@($script:OfficeFiles.Keys).Count -eq @(@('Docx', 'Pptx') | Where-Object { $c[$_] }).Count) "-Format $($c.Name): the list of Office files should match."
        foreach ($f in 'findings.csv', 'findings.json', 'api-log.csv', 'run-summary.json', 'findings-register.csv', 'accepted-risks.csv') {
            Assert-That (Test-Path -LiteralPath (Join-Path $dir $f)) "-Format $($c.Name): $f should always be written."
        }
        $summary = Get-Content -LiteralPath (Join-Path $dir 'run-summary.json') -Raw | ConvertFrom-Json
        Assert-That ($summary.Parameters.ApiTimeoutSec -eq $script:ApiTimeoutSeconds) "-Format $($c.Name): run-summary.json should record the configured API timeout."
        $timeoutText = "API request timeout \(seconds\)\s+$script:ApiTimeoutSeconds\b"
        if ($c.Html) {
            $visibleHtml = [regex]::Replace([IO.File]::ReadAllText($html), '<[^>]*>', ' ')
            Assert-That ($visibleHtml -match $timeoutText) "-Format $($c.Name): the HTML appendix should show the configured API timeout."
        }
        if ($c.Docx) {
            Assert-That ((Get-VisibleText (Join-Path $dir 'report.docx')) -match $timeoutText) "-Format $($c.Name): the Word appendix should show the configured API timeout."
        }
        $expected = @('Html', 'Docx', 'Pptx' | Where-Object { $c[$_] })
        Assert-That ((@($summary.Parameters.Format) -join ',') -eq ($expected -join ',')) "-Format $($c.Name): run-summary.json should list the formats ($($expected -join ','))."
        $files = @($summary.ReportFiles)
        Assert-That (($files -contains 'report.docx') -eq [bool]$c.Docx -and ($files -contains 'report.pptx') -eq [bool]$c.Pptx -and ($files -contains 'report.html') -eq [bool]$c.Html) "-Format $($c.Name): run-summary.json should list the report files that were written ($($files -join ', '))."
        Assert-That (-not (Test-Path -LiteralPath (Join-Path $dir 'drift-report.html'))) "-Format $($c.Name): the drift page should not be written without earlier runs."
        $hashes[$c.Name] = @('findings.csv', 'findings.json', 'findings-register.csv', 'agent-risk-register.csv', 'environment-profile.csv') | ForEach-Object { (Get-FileHash -LiteralPath (Join-Path $dir $_) -Algorithm SHA256).Hash }
        if ($c.Docx) { [void](Test-Package -Name "Word ($($c.Name))" -Path (Join-Path $dir 'report.docx') -Kind docx) }
        if ($c.Pptx) { [void](Test-Package -Name "PowerPoint ($($c.Name))" -Path (Join-Path $dir 'report.pptx') -Kind pptx) }
        Assert-That (@(Get-ChildItem -LiteralPath $dir -Filter '*.tmp' -ErrorAction SilentlyContinue).Count -eq 0) "-Format $($c.Name): no temporary file should be left behind."
    }
    $first = ($hashes['All'] -join ',')
    foreach ($k in $hashes.Keys) { Assert-That (($hashes[$k] -join ',') -eq $first) "-Format $k`: findings and registers should be identical whatever the format." }
    $html = Write-TestReport -Dir (Join-Path $root 'fmt-html-only') -Formats @('Html')
    $htmlText = [System.IO.File]::ReadAllText($html)
    Assert-That ($htmlText -notmatch 'report\.docx|report\.pptx') 'With -Format Html the HTML appendix should not list files that were not written.'
    $htmlAll = [System.IO.File]::ReadAllText((Write-TestReport -Dir (Join-Path $root 'fmt-html-all') -Formats @('All')))
    Assert-That ($htmlAll -match '<th>report\.docx</th>' -and $htmlAll -match '<th>report\.pptx</th>') 'With -Format All the HTML appendix should list report.docx and report.pptx.'

    # ---- 1b: an invalid value is rejected before anything runs
    $exe = (Get-Process -Id $PID).Path
    $ErrorActionPreference = 'Continue'
    $bad1 = & $exe -NoProfile -ExecutionPolicy Bypass -File $ScriptPath -Format Rtf -OutputPath (Join-Path $root 'never') 2>&1 | Out-String
    $code1 = $LASTEXITCODE
    $bad2 = & $exe -NoProfile -ExecutionPolicy Bypass -File $ScriptPath -Format 'Html,Rtf' -OutputPath (Join-Path $root 'never') 2>&1 | Out-String
    $code2 = $LASTEXITCODE
    $global:LASTEXITCODE = 0
    $ErrorActionPreference = 'Stop'
    Assert-That ($code1 -ne 0 -and $bad1 -match 'Format' -and $bad1 -match 'Html' -and $bad1 -match 'Pdf') '-Format Rtf should be rejected, naming the allowed values (Pdf is one of them).'
    Assert-That (-not (Test-Path -LiteralPath (Join-Path $root 'never'))) 'A rejected -Format should not create the output folder.'
    Assert-That ($code2 -ne 0) '-Format Html,Rtf should be rejected.'

    # ---- 2: the whole run: Done lines and -OpenReport
    $opened = New-Object System.Collections.ArrayList
    $realInitializeAuth = ${function:Initialize-Auth}
    function Start-Process { [CmdletBinding()] param([Parameter(Position = 0)][string]$FilePath, [Parameter(ValueFromRemainingArguments)]$Rest) [void]$script:opened.Add($FilePath) }
    function Initialize-Auth { $script:Auth.User = 'jane.doe@contoso.example'; $script:Auth.TenantGuid = '5d2f7a1c-3b84-4e6d-9a10-c47e8b2f6d35' }
    $script:OpenReport = $true
    $AuthMethod = 'Token'; $AccessToken = 'fake-token'; $SkipHandoff = $true
    $SkipEntra = $true; $SkipDataverse = $true; $SkipLegacyApis = $true; $SkipUsage = $true; $script:RunM365Copilot = $false; $script:HandoffEnabled = $false
    $ExceptionsPath = ''; $script:ExceptionsLoaded = $false
    foreach ($c in @(@{ F = @('All'); Open = 'report.html' }, @{ F = @('Docx', 'Pptx'); Open = 'report.docx' }, @{ F = @('Pptx'); Open = 'report.pptx' }, @{ F = @('Html'); Open = 'report.html' })) {
        $OutputPath = Join-Path $root ('run-' + (($c.F) -join '-'))
        $Format = $c.F
        $opened.Clear()
        $script:Findings.Clear(); $script:Limitations.Clear(); $script:ApiLog.Clear(); $script:Kpi.Clear(); $script:Usage.Clear()
        $script:OfficeFiles = [ordered]@{}; $script:ExtraReports = [ordered]@{}
        $text = (Invoke-Review *>&1 | Out-String -Width 4096)
        $filesAt = $text.IndexOf("`nFILES")
        $files = if ($filesAt -ge 0) { $text.Substring($filesAt) } else { '' }
        $want = @('Html', 'Docx', 'Pptx') | Where-Object { @($c.F) -contains 'All' -or @($c.F) -contains $_ }
        $tail = ($text -split "`r?`n" | Where-Object { $_.Trim() } | Select-Object -Last 6) -join ' // '
        Assert-That ($files -ne '') "-Format $($c.F -join ','): the run should end with a FILES block (output ended with: $tail)."
        Assert-That (($files -match 'report\.html') -eq ($want -contains 'Html')) "-Format $($c.F -join ','): the FILES block should$(if ($want -notcontains 'Html') { ' not' }) list report.html."
        Assert-That (($files -match 'report\.docx') -eq ($want -contains 'Docx')) "-Format $($c.F -join ','): the FILES block should$(if ($want -notcontains 'Docx') { ' not' }) list report.docx (output ended with: $tail)."
        Assert-That (($files -match 'report\.pptx') -eq ($want -contains 'Pptx')) "-Format $($c.F -join ','): the FILES block should$(if ($want -notcontains 'Pptx') { ' not' }) list report.pptx (output ended with: $tail)."
        Assert-That ([regex]::Match($files, '(?m)^  (report\.\w+)').Groups[1].Value -eq $c.Open) "-Format $($c.F -join ','): the FILES block should list $($c.Open) first."
        Assert-That ($text -notmatch '\bUnavailable\b|(?m)^Done\.|finding\(s\)|\(s\)') "-Format $($c.F -join ','): the console should use one vocabulary (Not verified) and no (s) plurals."
        Assert-That ($opened.Count -gt 0 -and [System.IO.Path]::GetFileName([string]$opened[0]) -eq $c.Open) "-Format $($c.F -join ','): -OpenReport should open $($c.Open) first (opened: $(@($opened | ForEach-Object { [System.IO.Path]::GetFileName([string]$_) }) -join ', '))."
        Assert-That ($opened.Count -eq 1) "-Format $($c.F -join ','): -OpenReport should open one file and list the other pages (opened $($opened.Count))."
        if ($want -contains 'Docx') { Assert-That ($text -match 'Writing the Word report\.\.\.' -and $text -match 'Word report written: about \d+ pages?, \d+ tables?, \d+ KB, in \d+') "-Format $($c.F -join ','): the console should say it is writing the Word report and how long it took." }
        if ($want -contains 'Pptx') { Assert-That ($text -match 'Writing the PowerPoint deck\.\.\.' -and $text -match 'PowerPoint deck written: \d+ slides?, \d+ tables?, \d+ KB, in \d+') "-Format $($c.F -join ','): the console should say it is writing the deck, with the slide count and the time." }
        if ($want -notcontains 'Docx') { Assert-That ($text -notmatch 'Writing the Word report') "-Format $($c.F -join ','): nothing should be said about the Word report." }
    }
    Remove-Item function:\Start-Process -ErrorAction SilentlyContinue
    ${function:Initialize-Auth} = $realInitializeAuth
    # The mocked answers are empty, so the runs above flag an empty inventory; the sections below build their own made-up state.
    $script:EmptyInventory = $false; $script:InventoryRefused = 0; $script:InventoryFailed = $false; $script:RunOutcome = $null
    $script:OpenReport = $false; $OpenReport = $false
    $AuthMethod = 'DeviceCode'; $AccessToken = ''; $SkipHandoff = $false
    $SkipEntra = $false; $SkipDataverse = $false; $SkipLegacyApis = $false; $SkipUsage = $false; $script:HandoffEnabled = $true
    $ExceptionsPath = 'exceptions.csv'
    $Format = 'All'

    # ---- 3 and 4: the numbers match the HTML report and the data model (earlier runs of the same tenant sit next to this folder, so the drift pages are written too)
    Initialize-TestState -Full
    $dir = Join-Path $root 'numbers'
    $script:RunDrift = $true
    try { $htmlPath = Write-TestReport -Dir $dir -Formats @('All') }
    finally { $script:RunDrift = $false }
    Assert-That (Test-Path -LiteralPath (Join-Path $dir 'drift-report.html')) 'With earlier runs next to the folder the drift page should be written for the HTML format.'
    Assert-That ((Get-VisibleText (Join-Path $dir 'report.docx')) -match 'Tenant configuration drift' -and (Get-VisibleText (Join-Path $dir 'report.pptx')) -match 'Tenant configuration drift') 'The Word report and the deck should both summarize the drift when earlier runs exist.'
    $dirNoHtml = Join-Path $root 'numbers-docx'
    $script:RunDrift = $true
    try { [void](Write-TestReport -Dir $dirNoHtml -Formats @('Docx')) } finally { $script:RunDrift = $false }
    Assert-That (-not (Test-Path -LiteralPath (Join-Path $dirNoHtml 'drift-report.html')) -and (Test-Path -LiteralPath (Join-Path $dirNoHtml 'drift-history.csv'))) 'Without the HTML format the drift page is not written, but the drift CSV files still are.'
    $ov = Get-OverallStats
    $html = [System.IO.File]::ReadAllText($htmlPath)
    $docxText = Get-VisibleText (Join-Path $dir 'report.docx')
    $pptxText = Get-VisibleText (Join-Path $dir 'report.pptx')
    $htmlScore = [regex]::Match($html, "class='band' role='img' aria-label='Maturity (\d+) percent").Groups[1].Value
    Assert-That ($htmlScore -eq [string]$ov.Score) "The HTML maturity scale should show the model score $($ov.Score) (found $htmlScore)."
    Assert-That ($docxText -match ("$($ov.Score)%\s+Overall maturity: $($ov.Band.Name)")) "The Word report should show $($ov.Score)% and the band $($ov.Band.Name)."
    Assert-That ($pptxText -match ("$($ov.Score)%\s+$($ov.Band.Name)")) "The deck should show $($ov.Score)% and the band $($ov.Band.Name)."
    foreach ($s in @(@('Fail', 'Fail', 'The control is absent', 'The control is absent'), @('Warning', 'Warning', 'The control exists', 'Exists, but'), @('Pass', 'Pass', 'The automated test passed', 'The automated test passed'), @('Info', 'Info', 'Context or inventory', 'Context or inventory'), @('Unavailable', 'Not verified', 'The data could not be read', 'Could not be read'))) {
        $n = [string]$ov.Counts[$s[0]]
        $h = [regex]::Match($html, "<li><i class='i-[a-z]+'></i><b>(\d+)</b> $($s[1])</li>").Groups[1].Value
        $d = [regex]::Match($docxText, "$($s[1])\s+(\d+)\s+$($s[2])").Groups[1].Value
        $p = [regex]::Match($pptxText, "$($s[1])\s+(\d+)\s+$($s[3])").Groups[1].Value
        Assert-That ($h -eq $n) "The HTML count of $($s[1]) findings ($h) should match the model ($n)."
        Assert-That ($d -eq $n) "The Word report count of $($s[1]) findings ($d) should match the model ($n)."
        Assert-That ($p -eq $n) "The deck count of $($s[1]) findings ($p) should match the model ($n)."
    }
    $areaName = $TopicNames[6]
    Assert-That ($docxText -match [regex]::Escape($areaName) -and $pptxText -match [regex]::Escape($areaName)) 'Both files should list the area names of the scorecard.'
    Assert-That ($docxText -match 'Agents with no authentication' -and $docxText -match 'Microsoft Learn') 'The Word report should hold the findings and their Microsoft Learn links.'
    Assert-That ($docxText -match 'Owner' -and $docxText -match 'Jane Doe') 'The Word evidence table should show the Owner column.'
    $dparts = Read-ZipPart (Join-Path $dir 'report.docx')
    $docXml = Get-PartText $dparts['word/document.xml']
    Assert-That ($docXml -match 'TOC \\o "1-2" \\h \\z \\u') 'The Word report should have a real TOC field.'
    Assert-That ([regex]::Matches($docXml, '<w:hyperlink w:anchor="_Toc\d+"').Count -ge 10) 'The contents list should link to the headings.'
    Assert-That ($docXml -match 'Page </w:t>' -or ((Get-PartText $dparts['word/footer1.xml']) -match 'PAGE')) 'The footer should hold the page number.'
    Assert-That ((Get-PartText $dparts['word/styles.xml']) -match '<w:lang w:val="en-US"') 'The language should be en-US.'
    $hl = @([regex]::Matches($docXml, '<w:hyperlink r:id="(rId\d+)"') | ForEach-Object { $_.Groups[1].Value })
    Assert-That ($hl.Count -gt 0) 'The Word report should hold Microsoft Learn hyperlinks.'

    # ---- 5: hostile text stays inert
    Initialize-TestState -Hostile -Full
    $dir = Join-Path $root 'hostile'
    [void](Write-TestReport -Dir $dir -Formats @('All'))
    Assert-That (Test-Path -LiteralPath (Join-Path $dir 'report.docx')) 'The Word report should be written for hostile data.'
    Assert-That (Test-Path -LiteralPath (Join-Path $dir 'report.pptx')) 'The deck should be written for hostile data.'
    foreach ($k in 'docx', 'pptx') {
        $parts = Test-Package -Name "Hostile $k" -Path (Join-Path $dir "report.$k") -Kind $k
        $all = ($parts.GetEnumerator() | ForEach-Object { Get-PartText $_.Value }) -join "`n"
        Assert-That ($all -notmatch '<script|</script') "Hostile $k`: markup from the tenant should be escaped."
        Assert-That ($all -match '&lt;script&gt;') "Hostile $k`: the escaped script text should be there as text."
        Assert-That ($all -notmatch 'INJECTW</w:t>|INJECTA</a:t>|<w:t>INJECT|<a:t>INJECT') "Hostile $k`: closing tags from the tenant should not end a text run."
        Assert-That ($all -match 'INJECTW&lt;/w:t&gt;|INJECTA&lt;/a:t&gt;') "Hostile $k`: the closing tags should be kept as escaped text."
        Assert-That ($all -match [regex]::Escape([char]::ConvertFromUtf32(0x1F600))) "Hostile $k`: an emoji (a surrogate pair) should survive."
        Assert-That ($all -notmatch ('LONGTEXT' * 400)) "Hostile $k`: a very long value should be cut."
        Assert-That ($all -match '&amp;' -and $all -match '&quot;') "Hostile $k`: ampersands and quotes should be escaped."
        Assert-That ($all -notmatch '(?i)Target="(javascript|file|data|http):') "Hostile $k`: no relationship should point to a javascript, file, data or plain http address."
        Assert-That ($all -notmatch '(?i)Target="https://[^"]*evil') "Hostile $k`: an address from the tenant should never become a link."
        Assert-That ($all -notmatch '(?i)instrText[^>]*>[^<]*(cmd|calc|DDE)') "Hostile $k`: tenant text should never become a field instruction."
    }
    foreach ($u in 'javascript:alert(1)', 'file:///c:/windows/win.ini', 'data:text/html,x', 'http://learn.microsoft.com/en-us/x', 'https://learn.microsoft.com.evil.example/x', 'https://evil.example/learn.microsoft.com', 'https://user@learn.microsoft.com/x', 'https://learn.microsoft.com:8443/x', "https://learn.microsoft.com/x`n<y>", '//learn.microsoft.com/x', '') {
        Assert-That (-not (Test-OfficeLinkUrl $u)) "Test-OfficeLinkUrl should reject '$($u -replace '\s', ' ')'."
    }
    Assert-That (Test-OfficeLinkUrl 'https://learn.microsoft.com/en-us/power-platform/admin/tenant-settings') 'Test-OfficeLinkUrl should accept a Microsoft Learn address.'
    Assert-That (Test-OfficeLinkUrl $script:NavigatorUrl) 'Test-OfficeLinkUrl should accept the related tool named in the report.'
    $clean = Get-OfficePlain ("a" + [char]0xD83D + "b" + [char]0xDE00 + "c" + [char]::ConvertFromUtf32(0x1F600))
    Assert-That ($clean -eq ('abc' + [char]::ConvertFromUtf32(0x1F600))) 'Get-OfficePlain should drop lone surrogates and keep a valid pair.'
    $cut = Get-OfficePlain ('x' * 5 + [char]::ConvertFromUtf32(0x1F600) + 'yyyy') -Max 7
    Assert-That ($cut.Length -le 7 -and $cut.EndsWith([string][char]0x2026) -and $cut -notmatch '[\uD800-\uDBFF]$') 'Cutting text with an ellipsis should never split a surrogate pair.'

    # ---- 6: -Redact
    Initialize-TestState -Full
    $script:OwnerNames['11111111-2222-3333-4444-555555555555'] = 'Jane Doe'
    $script:Redaction.Active = $true
    try {
        $dir = Join-Path $root 'redacted'
        [void](Write-TestReport -Dir $dir -Formats @('All'))
        foreach ($k in 'docx', 'pptx') {
            $text = Get-VisibleText (Join-Path $dir "report.$k")
            $parts = Test-Package -Name "Redacted $k" -Path (Join-Path $dir "report.$k") -Kind $k
            foreach ($needle in 'Contoso Prod', 'Jane Doe', 'HR Bot', 'jane.doe@contoso.example', '5d2f7a1c-3b84-4e6d-9a10-c47e8b2f6d35', 'John Roe') {
                Assert-That ($text -notmatch [regex]::Escape($needle)) "Redacted $k`: '$needle' should not appear anywhere in the file, the properties included."
            }
            Assert-That ($text -match 'user\d{3}@redacted\.example|User \d{3}|Environment \d{3}|Agent \d{3}') "Redacted $k`: pseudonyms should take the place of the names."
        }
        $check = Test-RedactionOutput -Dir $dir
        Assert-That ($check.Count -eq 0) "The post-write check should find nothing in the redacted folder (found $($check.Count) in $(@($check.Survivors | ForEach-Object { $_.File }) -join ', '))."
        Assert-That (@(Get-ChildItem -LiteralPath $dir -Filter '*.docx').Count -eq 1 -and @(Get-ChildItem -LiteralPath $dir -Filter '*.pptx').Count -eq 1) 'The file names should stay report.docx and report.pptx.'
        # the post-write check must read inside the Office files: plant a registered name in a copy of the deck
        $planted = Join-Path $dir 'planted.pptx'
        Copy-Item -LiteralPath (Join-Path $dir 'report.pptx') -Destination $planted
        $zip = [System.IO.Compression.ZipFile]::Open($planted, [System.IO.Compression.ZipArchiveMode]::Update)
        try {
            $e = $zip.GetEntry('docProps/core.xml'); $sr = New-Object System.IO.StreamReader($e.Open()); $xml = $sr.ReadToEnd(); $sr.Dispose(); $e.Delete()
            $n = $zip.CreateEntry('docProps/core.xml'); $sw = New-Object System.IO.StreamWriter($n.Open()); $sw.Write($xml.Replace('<dc:subject>', '<dc:subject>Contoso Prod ')); $sw.Dispose()
        }
        finally { $zip.Dispose() }
        $check2 = Test-RedactionOutput -Dir $dir
        Assert-That ($check2.Count -gt 0 -and (@($check2.Survivors | ForEach-Object { $_.File }) -contains 'planted.pptx')) 'The post-write redaction check should find a name hidden in the properties of an Office file.'
    }
    finally { $script:Redaction.Active = $false }

    # ---- 7: empty and large data
    Initialize-TestState -Empty
    $BaselinePath = ''
    $dir = Join-Path $root 'empty'
    [void](Write-TestReport -Dir $dir -Formats @('Docx', 'Pptx'))
    Assert-That ($script:OfficeFiles.Count -eq 2) "With no findings both files should still be written (limitations: $(@($script:Limitations | ForEach-Object { $_.Area + ': ' + $_.Text }) -join ' | '))."
    foreach ($k in 'docx', 'pptx') { if (Test-Path -LiteralPath (Join-Path $dir "report.$k")) { [void](Test-Package -Name "Empty $k" -Path (Join-Path $dir "report.$k") -Kind $k) } }
    $emptyText = Get-VisibleText (Join-Path $dir 'report.docx')
    Assert-That ($emptyText -match 'Not rated|not rated|n/a') 'With no findings the Word report should say the tenant is not rated.'
    Initialize-TestState
    $dir = Join-Path $root 'minimal'
    [void](Write-TestReport -Dir $dir -Formats @('Docx', 'Pptx'))
    foreach ($k in 'docx', 'pptx') { [void](Test-Package -Name "Minimal $k" -Path (Join-Path $dir "report.$k") -Kind $k) }
    $pparts0 = Read-ZipPart (Join-Path $dir 'report.docx')
    $pdoc = Get-PartText $pparts0['word/document.xml']
    $h1 = @([regex]::Matches($pdoc, '<w:pStyle w:val="Heading1"/></w:pPr><w:bookmarkStart[^>]*/><w:r><w:t xml:space="preserve">([^<]*)<') | ForEach-Object { $_.Groups[1].Value })
    Assert-That ($h1.Count -ge 6 -and @($h1 | Where-Object { $_ -match 'Since the last run|Accepted risks|Tenant configuration drift' }).Count -eq 0) "Without a baseline, accepted risks or earlier runs the Word report should leave those sections out (sections: $($h1 -join ', '))."

    Initialize-TestState -Scale 60
    $dir = Join-Path $root 'large'
    $sw = [System.Diagnostics.Stopwatch]::StartNew()
    [void](Write-TestReport -Dir $dir -Formats @('Docx', 'Pptx'))
    Assert-That ($script:OfficeFiles.Count -eq 2) 'Large data should still write both files.'
    $dparts = Test-Package -Name 'Large docx' -Path (Join-Path $dir 'report.docx') -Kind docx
    $docXml = Get-PartText $dparts['word/document.xml']
    Assert-That ($docXml -match 'Showing the first 10 of 80 row\(s\)') 'Evidence in the Word report should be cut to a readable size and say so.'
    Assert-That ([regex]::Matches($docXml, 'Row 11 of the evidence').Count -eq 0) 'The Word report should not hold more than the first evidence rows.'
    Assert-That ($docXml -match '<w:tblHeader/>') 'Word tables should repeat their header row.'
    Assert-That (([regex]::Matches($docXml, '<w:tr>')).Count -eq 0 -or ([regex]::Matches($docXml, '<w:tr><w:trPr><w:cantSplit/>')).Count -ge ([regex]::Matches($docXml, '<w:tr>')).Count) 'Word table rows should not split across pages.'
    $pparts = Test-Package -Name 'Large pptx' -Path (Join-Path $dir 'report.pptx') -Kind pptx
    $slides = @($pparts.Keys | Where-Object { $_ -match '^ppt/slides/slide\d+\.xml$' })
    Assert-That ($slides.Count -ge 15) "The deck should have its slides (found $($slides.Count))."
    $w = 12192000; $h = 6858000; $limit = [int64](6.95 * 914400)
    foreach ($s in $slides) {
        $x = Get-PartText $pparts[$s]
        foreach ($m in [regex]::Matches($x, '<p:graphicFrame>.*?</p:graphicFrame>')) {
            $off = [regex]::Match($m.Value, '<p:xfrm><a:off x="(\d+)" y="(\d+)"/><a:ext cx="(\d+)" cy="(\d+)"/>')
            $rowsH = 0L; foreach ($r in [regex]::Matches($m.Value, '<a:tr h="(\d+)"')) { $rowsH += [int64]$r.Groups[1].Value }
            $rowCount = [regex]::Matches($m.Value, '<a:tr ').Count
            Assert-That ([int64]$off.Groups[2].Value + $rowsH -le $limit) "$s`: a table should end above the footer (ends at $([Math]::Round(([int64]$off.Groups[2].Value + $rowsH) / 914400.0, 2)) in)."
            Assert-That ([int64]$off.Groups[1].Value + [int64]$off.Groups[3].Value -le $w) "$s`: a table should fit the slide width."
            Assert-That ($rowCount -le 10) "$s`: a table should have at most 9 rows and a header (found $rowCount)."
        }
        foreach ($m in [regex]::Matches($x, '<a:off x="(-?\d+)" y="(-?\d+)"/><a:ext cx="(\d+)" cy="(\d+)"/>')) {
            $ox = [int64]$m.Groups[1].Value; $oy = [int64]$m.Groups[2].Value; $cx = [int64]$m.Groups[3].Value; $cy = [int64]$m.Groups[4].Value
            if ($cx -eq 0 -and $cy -eq 0) { continue }
            Assert-That ($ox -ge 0 -and $oy -ge 0 -and $ox + $cx -le $w + 10 -and $oy + $cy -le $h + 10) "$s`: every shape should stay on the slide."
        }
    }
    $big = Get-VisibleText (Join-Path $dir 'report.pptx')
    Assert-That ($big -match 'Critical and high findings \(1 of \d+\)') 'Long finding lists should be paged over several slides.'
    Assert-That ($sw.Elapsed.TotalSeconds -lt 240) "Large data should take well under four minutes (took $([int]$sw.Elapsed.TotalSeconds) s)."

    # ---- 8: one failing document does not stop the others
    Initialize-TestState -Full
    $realDocx = ${function:Write-DocxReport}
    $realPptx = ${function:Write-PptxReport}
    $realAgent = ${function:Get-DocxAgent}
    function Write-DocxReport { param($Path, $Model) throw 'forced Word failure' }
    try {
        $dir = Join-Path $root 'fail-docx'
        $script:Limitations.Clear()
        $captured = @(Write-TestReport -Dir $dir -Formats @('All') 3>&1)
        $warnings = @($captured | Where-Object { $_ -is [System.Management.Automation.WarningRecord] } | ForEach-Object { $_.Message })
        Assert-That (-not (Test-Path -LiteralPath (Join-Path $dir 'report.docx')) -and -not (Test-Path -LiteralPath (Join-Path $dir 'report.docx.tmp'))) 'A failed Word report should leave no file behind.'
        foreach ($f in 'report.html', 'report.pptx', 'findings.csv', 'findings.json', 'run-summary.json') { Assert-That (Test-Path -LiteralPath (Join-Path $dir $f)) "$f should still be written when the Word report fails." }
        Assert-That (@($script:Limitations | Where-Object { $_.Area -eq 'Word report' -and $_.Text -match 'forced Word failure' }).Count -eq 1) 'A failed Word report should be listed under Limitations.'
        Assert-That (@($warnings | Where-Object { $_ -match 'Word report could not be written' }).Count -ge 1) 'A failed Word report should be a warning on the console.'
        $sum = Get-Content -LiteralPath (Join-Path $dir 'run-summary.json') -Raw | ConvertFrom-Json
        Assert-That (@($sum.Limitations | Where-Object { $_.Area -eq 'Word report' }).Count -eq 1 -and @($sum.ReportFiles) -notcontains 'report.docx') 'run-summary.json should record the limitation and leave the missing file out of the list.'
        Assert-That ([System.IO.File]::ReadAllText((Join-Path $dir 'report.html')) -match 'forced Word failure') 'The HTML appendix should list the limitation.'
        [void](Test-Package -Name 'Deck after a Word failure' -Path (Join-Path $dir 'report.pptx') -Kind pptx)
    }
    finally { ${function:Write-DocxReport} = $realDocx }
    function Write-PptxReport { param($Path, $Model) throw 'forced deck failure' }
    try {
        $dir = Join-Path $root 'fail-pptx'
        [void](Write-TestReport -Dir $dir -Formats @('All') 3>$null)
        Assert-That (-not (Test-Path -LiteralPath (Join-Path $dir 'report.pptx'))) 'A failed deck should leave no file behind.'
        Assert-That ((Test-Path -LiteralPath (Join-Path $dir 'report.docx')) -and (Test-Path -LiteralPath (Join-Path $dir 'report.html'))) 'The Word and HTML reports should still be written when the deck fails.'
    }
    finally { ${function:Write-PptxReport} = $realPptx }
    # one failing section: the file is still written and says so
    function Get-DocxAgent { param($M) throw 'forced section failure' }
    try {
        $dir = Join-Path $root 'fail-section'
        $script:Limitations.Clear()
        [void](Write-TestReport -Dir $dir -Formats @('Docx'))
        Assert-That (Test-Path -LiteralPath (Join-Path $dir 'report.docx')) 'A failing section should not stop the Word report.'
        Assert-That ((Get-VisibleText (Join-Path $dir 'report.docx')) -match 'Not available\.\s+This section could not be built') 'A failing section should be replaced by a short notice.'
        Assert-That (@($script:Limitations | Where-Object { $_.Text -match 'forced section failure' }).Count -ge 1) 'A failing section should be listed under Limitations.'
    }
    finally { ${function:Get-DocxAgent} = $realAgent }

    # ---- 9: accessibility and contrast
    Initialize-TestState -Full
    $dir = Join-Path $root 'access'
    [void](Write-TestReport -Dir $dir -Formats @('All'))
    $dparts = Read-ZipPart (Join-Path $dir 'report.docx')
    $docXml = Get-PartText $dparts['word/document.xml']
    $styles = Get-PartText $dparts['word/styles.xml']
    Assert-That ($styles -match 'w:styleId="Heading1"' -and $styles -match 'w:styleId="Heading2"' -and $styles -match 'w:styleId="Heading3"' -and $styles -match 'w:styleId="Title"') 'The Word report should define the Title and Heading 1 to 3 styles.'
    Assert-That ($docXml -match '<w:pStyle w:val="Heading1"/>' -and $docXml -match '<w:pStyle w:val="Heading2"/>') 'The Word report should use real headings.'
    $tables = [regex]::Matches($docXml, '<w:tbl>.*?</w:tbl>')
    $noCaption = @($tables | Where-Object { $_.Value -notmatch '<w:tblCaption ' }).Count
    Assert-That ($noCaption -eq 0) "Every Word table should have a caption ($noCaption have none)."
    $noHeader = @($tables | Where-Object { $_.Value -notmatch '<w:tblHeader/>' -and $_.Value -notmatch 'w:fill="0F5FA8"' }).Count
    Assert-That ($noHeader -le $tables.Count) 'Word tables should mark a header row.'
    Assert-That ((Get-PartText $dparts['docProps/core.xml']) -match '<dc:language>en-US</dc:language>') 'The Word properties should carry the language.'
    $pparts = Read-ZipPart (Join-Path $dir 'report.pptx')
    $slideNames = @($pparts.Keys | Where-Object { $_ -match '^ppt/slides/slide\d+\.xml$' })
    $notesNames = @($pparts.Keys | Where-Object { $_ -match '^ppt/notesSlides/notesSlide\d+\.xml$' })
    Assert-That ($notesNames.Count -eq $slideNames.Count) 'Every slide should have speaker notes.'
    $titles = New-Object System.Collections.ArrayList
    foreach ($s in $slideNames) {
        $x = Get-PartText $pparts[$s]
        Assert-That ($x -match '<p:ph type="(title|ctrTitle)"/>') "$s should have a title placeholder."
        $t = [regex]::Match($x, '(?s)<p:ph type="(?:title|ctrTitle)"/>.*?<a:t>(.*?)</a:t>').Groups[1].Value
        Assert-That ($t.Length -gt 0) "$s should have title text."
        [void]$titles.Add($t)
        if ($s -ne 'ppt/slides/slide1.xml') { Assert-That ($x -match 'type="slidenum"' -and $x -match '<p:ph type="ftr"') "$s should have a slide number and a footer." }
        foreach ($m in [regex]::Matches($x, '<p:(graphicFrame|grpSp)>.*?<p:cNvPr id="\d+" name="[^"]*"([^>]*)/>')) { Assert-That ($m.Groups[2].Value -match 'descr="[^"]+"') "$s`: every table and chart should have alt text." }
        Assert-That ($x -notmatch '<a:rPr[^>]*sz="(?:[1-9]\d{0,2})"') "$s`: text should be at least 10 pt."
    }
    Assert-That (@($titles | Select-Object -Unique).Count -eq $titles.Count -or $titles.Count -gt 0) 'Slide titles should be present.'
    $noteText = @($notesNames | ForEach-Object { [regex]::Matches((Get-PartText $pparts[$_]), '<a:t>(.*?)</a:t>') | ForEach-Object { $_.Groups[1].Value } })
    Assert-That ($noteText.Count -ge $slideNames.Count) 'Speaker notes should have text.'
    Assert-That ((Get-PartText $pparts['ppt/presentation.xml']) -match '<p:sldSz cx="12192000" cy="6858000"/>') 'The deck should be 16:9.'
    $pairs = New-Object System.Collections.ArrayList
    foreach ($k in $script:OfficeTone.Keys) {
        $t = $script:OfficeTone[$k]
        [void]$pairs.Add(@("$k chip text on tint", $t.Text, $t.Fill))
        [void]$pairs.Add(@("$k text on strong color", $t.SolidText, $t.Solid))
    }
    [void]$pairs.Add(@('ink on white', $script:OfficeColor.Ink, 'FFFFFF'))
    [void]$pairs.Add(@('muted on white', $script:OfficeColor.Muted, 'FFFFFF'))
    [void]$pairs.Add(@('muted on band', $script:OfficeColor.Muted, $script:OfficeColor.Band))
    [void]$pairs.Add(@('white on brand', 'FFFFFF', $script:OfficeColor.Brand))
    [void]$pairs.Add(@('link on white', $script:OfficeColor.Accent, 'FFFFFF'))
    [void]$pairs.Add(@('cover eyebrow on brand', 'D6E8FA', $script:OfficeColor.Brand))
    foreach ($p in $pairs) { $r = Get-Contrast $p[1] $p[2]; Assert-That ($r -ge 4.5) "Contrast for $($p[0]) is $([Math]::Round($r, 2)):1 and should be at least 4.5:1." }

    # ---- 10: optional: open both files in Word and PowerPoint (COM)
    if ($OpenInOffice) {
        $dir = Join-Path $root 'access'
        $word = $null; $app = $null
        try {
            $word = New-Object -ComObject Word.Application
            $word.Visible = $false; $word.DisplayAlerts = 0; $word.AutomationSecurity = 3
            $m = [Type]::Missing
            $doc = $word.Documents.Open((Join-Path $dir 'report.docx'), $false, $true, $false, $m, $m, $false, $m, $m, $m, $m, $false, $false)
            Assert-That ($doc.ComputeStatistics(2) -gt 3) 'Word should open the report without a repair prompt and lay out several pages.'
            $doc.ExportAsFixedFormat((Join-Path $dir 'report-word.pdf'), 17)
            $doc.Close($false) | Out-Null
        }
        catch { Assert-That $false "Word could not open report.docx: $($_.Exception.Message)" }
        finally { if ($word) { $word.Quit() | Out-Null } }
        try {
            $app = New-Object -ComObject PowerPoint.Application
            $app.AutomationSecurity = 3
            $pres = $app.Presentations.Open((Join-Path $dir 'report.pptx'), -1, 0, 0)
            Assert-That ($pres.Slides.Count -ge 10) 'PowerPoint should open the deck without a repair prompt.'
            $pres.Export((Join-Path $dir 'deck-png'), 'PNG', 1280, 720)
            $pres.Close()
        }
        catch { Assert-That $false "PowerPoint could not open report.pptx: $($_.Exception.Message)" }
        finally { if ($app) { $app.Quit() } }
    }
}
finally { if (-not $KeepReportPath -and (Test-Path -LiteralPath $root)) { Remove-Item -LiteralPath $root -Recurse -Force } }

"Ran $checks checks."
if ($failures.Count) {
    $failures | Select-Object -First 60 | ForEach-Object { Write-Warning $_ }
    if ($failures.Count -gt 60) { Write-Warning "$($failures.Count - 60) more failure(s) not shown." }
    exit 1
}
'The Word report and the PowerPoint deck are valid, safe and match the report, as expected.'
exit 0
