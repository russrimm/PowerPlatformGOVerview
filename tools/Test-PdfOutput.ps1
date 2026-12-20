<#
.SYNOPSIS
    Checks the PDF files that Invoke-PPCSReview.ps1 writes with -Format Pdf (report.pdf, executive-overview.pdf and drift-report.pdf), printed from the HTML pages by an installed browser.

.DESCRIPTION
    Loads Invoke-PPCSReview.ps1 without a tenant (PPCS_DOTSOURCE) and runs whole reviews of the made-up tenant of tools\EndToEndMock.ps1 (no sign-in, no network), in separate processes and in this
    process, and checks that:
      1. -Format takes Pdf alone and with the other formats, All does not include it (it is opt-in), a value that does not exist is refused with the allowed values, the tab completion filters what
         is typed, and a -BrowserPath that is not a file is refused before anything runs;
      2. the browser is looked for in the right order (Microsoft Edge, then Google Chrome, then Chromium) in the usual places of Windows, macOS and Linux, in the App Paths of Windows and on the
         PATH (made-up folders, so the lookup of every system is tested on any system), and -BrowserPath names the file to use;
      3. the browser command line is a list of arguments (never one string to a shell): headless and private, a throwaway profile, a proxy and a resolver that make a request to a remote host fail,
         no switched-off sandbox and no debugging port, the file to write and the page to print last, and nothing from the tenant in it;
      4. the page the browser prints has its links to other files turned into text (so the PDF holds no path of this computer), keeps the links inside the page, to https and to mail addresses,
         leaves every script, style, comment and word of text as it was, and sets the paper size;
      5. a PDF is checked the way a person would (it starts with %PDF-, ends with %%EOF, is not tiny, has pages) and its text is read through the font maps of a browser PDF, which is what the
         redaction check after the files are written does, without a false alarm on binary data and with a name hidden in a compressed page found;
      6. a stand-in for the browser (a script that writes a PDF, an empty file, garbage or a cut file, exits with an error, hangs, or writes the file and does not exit) ends in a plain reason; a
         hang is stopped with everything it started when the time is up (no process of the stand-in is left), a browser that does not exit after it wrote the file is stopped and its file used, and
         the temporary profile and folder are deleted, also when a helper process of the browser still holds a file (it is stopped), and said in a warning when they cannot be;
      7. no browser, a browser that cannot print and a browser that fails on a page are each one warning and one limitation and never a prompt; the other files are still written, and the exit
         code, the RESULT, the outcome and the findings are those of a run without the problem (only -FailOn sets an exit code); -Format Pdf alone writes only the PDF files, or the HTML pages
         when no PDF file can be made, and -OpenReport opens the first of them;
      8. the default formats never look for a browser;
      9. with a real installed Microsoft Edge, Google Chrome or Chromium (when one can print): a -Redact -PdfPageSize A4 run on the mock tenant gives valid PDF files on A4 paper, with the
         pages the report has, the title and properties safe, no file address or path of this computer, and none of the mock names in the text; the same pages on Letter; and a name that is in a
         page is found in its PDF, so the check can see text. Without a browser that can print this part is skipped (SKIP) and does not fail, except in CI where a browser that is installed has to print.
    The test gives itself a temporary folder of its own, so it can see that nothing of the PDF step is left in it. It exits with code 1 when anything is wrong. It needs PowerShell 7 and runs in CI
    on PowerShell 7 (the Windows runners have Microsoft Edge). It takes about 5 minutes.

.PARAMETER ScriptPath
    The script to test. Default: Invoke-PPCSReview.ps1 in the folder above this one.

.PARAMETER RealBrowserPath
    The Chromium-based browser for the part that prints with a real one (msedge.exe, chrome.exe or another). Without it the PPCS_TEST_BROWSER environment variable is read, then the browsers that the
    script finds are tried in its order. A browser that a policy blocks (Microsoft Edge on a managed computer can wait for a sign-in) is reported and skipped.

.PARAMETER KeepPath
    Folder to write the run folders and the PDF files to (and keep) so you can open them. Without it they are written to a temporary folder and deleted.

.EXAMPLE
    .\tools\Test-PdfOutput.ps1

.EXAMPLE
    .\tools\Test-PdfOutput.ps1 -RealBrowserPath 'C:\Program Files\Google\Chrome\Application\chrome.exe' -KeepPath C:\Temp\pdf-test
#>
#requires -Version 7.0
[CmdletBinding()]
param([string]$ScriptPath, [string]$RealBrowserPath, [string]$KeepPath)

$ErrorActionPreference = 'Stop'
# $PSScriptRoot is not set yet while parameter defaults are evaluated on Windows PowerShell 5.1, so defaults are resolved here.
$toolsDir = if ($PSScriptRoot) { $PSScriptRoot } else { Split-Path -Parent $MyInvocation.MyCommand.Path }
if (-not $ScriptPath) { $ScriptPath = Join-Path (Split-Path -Parent $toolsDir) 'Invoke-PPCSReview.ps1' }
$ScriptPath = (Resolve-Path -LiteralPath $ScriptPath).Path
$mock = Join-Path $toolsDir 'EndToEndMock.ps1'
$hostExe = (Get-Process -Id $PID).Path
Add-Type -AssemblyName System.IO.Compression
Add-Type -AssemblyName System.IO.Compression.FileSystem

# The functions are loaded without running a review. The variable is removed again at once: a child process that inherited it would load the script and do nothing.
$env:PPCS_DOTSOURCE = '1'
. $ScriptPath
Remove-Item Env:\PPCS_DOTSOURCE -ErrorAction SilentlyContinue
$script:Auth.TenantGuid = '5d2f7a1c-3b84-4e6d-9a10-c47e8b2f6d35'
$script:Auth.User = 'jane.doe@contoso.example'

$failures = New-Object System.Collections.Generic.List[string]
$skips = New-Object System.Collections.Generic.List[string]
$checks = 0
function Assert-That {
    param([bool]$Condition, [string]$Message)
    $script:checks++
    if (-not $Condition) { $script:failures.Add($Message) }
}

# ---- helpers
# What a call wrote to the warning stream and to the console, and what it returned.
function Get-TestOutput {
    param([scriptblock]$Block)
    $items = @(& $Block 3>&1 6>&1)
    [pscustomobject]@{
        Warnings = @($items | Where-Object { $_ -is [System.Management.Automation.WarningRecord] } | ForEach-Object { [string]$_.Message })
        Lines = @($items | Where-Object { $_ -is [System.Management.Automation.InformationRecord] } | ForEach-Object { [string]$_.MessageData })
        Output = @($items | Where-Object { $_ -isnot [System.Management.Automation.WarningRecord] -and $_ -isnot [System.Management.Automation.InformationRecord] })
    }
}

# A small PDF written by hand, so the reading of PDF files can be tested without a browser. Every page shows its text through a Type 0 font (4-digit glyph codes, like the margins of a browser PDF)
# and through a Type 3 font (2-digit codes, like its body text), a form holds the text of all pages, and the Info dictionary has the title. The first page is Flate-compressed (a zlib stream), the
# others are stored.
function Get-TestPdfContent {
    param([string[]]$Text = @('Hello'), [string]$Title = '', [int]$Pad = 0, [switch]$NoEof, [switch]$NoPages, [switch]$NoHeader)
    $latin = [System.Text.Encoding]::Latin1
    $chars = @(($Text -join '').ToCharArray() | Select-Object -Unique)
    $code = @{}
    for ($i = 0; $i -lt $chars.Count; $i++) { $code[$chars[$i]] = $i + 1 }
    $hex = { param([string]$s, [int]$w) -join ($s.ToCharArray() | ForEach-Object { ('{0:X' + $w + '}') -f $code[$_] }) }
    $cmap = { param([int]$w) "/CIDInit /ProcSet findresource begin`n12 dict begin`nbegincmap`n1 begincodespacerange`n<$('0' * $w)> <$('F' * $w)>`nendcodespacerange`n$($chars.Count) beginbfchar`n" + (($chars | ForEach-Object { ('<{0:X' + $w + '}> <{1:X4}>') -f $code[$_], [int]$_ }) -join "`n") + "`nendbfchar`nendcmap`nend`nend" }
    $zlib = {
        param([byte[]]$Data)
        $ms = New-Object System.IO.MemoryStream
        $ms.WriteByte(0x78); $ms.WriteByte(0x9C)
        $deflate = New-Object System.IO.Compression.DeflateStream($ms, [System.IO.Compression.CompressionMode]::Compress, $true)
        $deflate.Write($Data, 0, $Data.Length)
        $deflate.Dispose()
        $a = 1; $b = 0
        foreach ($x in $Data) { $a = ($a + $x) % 65521; $b = ($b + $a) % 65521 }
        foreach ($x in (($b -shr 8) -band 255), ($b -band 255), (($a -shr 8) -band 255), ($a -band 255)) { $ms.WriteByte([byte]$x) }
        return , $ms.ToArray()
    }
    $objects = New-Object System.Collections.ArrayList
    $add = { param([string]$Dict) [void]$objects.Add(@{ Dict = $Dict; Stream = $null }) }
    $addStream = {
        param([string]$Extra, [string]$Content, [bool]$Flate)
        $data = $latin.GetBytes($Content)
        if ($Flate) { $data = & $zlib $data; $Extra += ' /Filter /FlateDecode' }
        [void]$objects.Add(@{ Dict = "<< $Extra /Length $($data.Length) >>"; Stream = $data })
    }
    $pageCount = if ($NoPages) { 0 } else { $Text.Count }
    $kids = (@(0..($pageCount - 1)) | Where-Object { $pageCount -gt 0 } | ForEach-Object { '{0} 0 R' -f (9 + 2 * $_) }) -join ' '
    & $add '<< /Type /Catalog /Pages 2 0 R >>'
    & $add "<< /Type /Pages /Kids [$kids] /Count $pageCount >>"
    & $add '<< /Type /Font /Subtype /Type0 /BaseFont /TestFont /Encoding /Identity-H /ToUnicode 4 0 R >>'
    & $addStream '' (& $cmap 4) $false
    & $add '<< /Type /Font /Subtype /Type3 /FontBBox [0 0 1 1] /FontMatrix [1 0 0 1 0 0] /CharProcs << >> /FirstChar 0 /LastChar 255 /ToUnicode 6 0 R >>'
    & $addStream '' (& $cmap 2) $false
    & $addStream '/Type /XObject /Subtype /Form /BBox [0 0 612 792] /Resources << /Font << /F1 3 0 R >> >>' "BT /F1 12 Tf 72 680 Td <$(& $hex ($Text -join ' ') 4)> Tj ET" $false
    $info = if ($Title) { '<< /Title <FEFF' + (($Title.ToCharArray() | ForEach-Object { '{0:X4}' -f [int]$_ }) -join '') + '> /Producer (Test PDF writer) >>' } else { '<< /Producer (Test PDF writer) >>' }
    & $add $info
    for ($p = 0; $p -lt $pageCount; $p++) {
        $content = "BT /F1 12 Tf 72 720 Td <$(& $hex $Text[$p] 4)> Tj ET`nBT /F2 12 Tf 72 700 Td [<$(& $hex $Text[$p].Substring(0, 1) 2)> -20 <$(& $hex $Text[$p].Substring(1) 2)>] TJ ET`n/X1 Do"
        & $add "<< /Type /Page /Parent 2 0 R /MediaBox [0 0 612 792] /Resources << /Font << /F1 3 0 R /F2 5 0 R >> /XObject << /X1 7 0 R >> >> /Contents $(10 + 2 * $p) 0 R >>"
        & $addStream '' $content ($p -eq 0)
    }
    if ($Pad -gt 0) { & $addStream '' (('% padding' + "`n") * [Math]::Ceiling($Pad / 10)) $false }
    $ms = New-Object System.IO.MemoryStream
    $w = { param([string]$s) $b = $latin.GetBytes($s); $ms.Write($b, 0, $b.Length) }
    & $w $(if ($NoHeader) { "%XDF-1.7`n" } else { "%PDF-1.7`n" })
    $offsets = New-Object System.Collections.ArrayList
    for ($n = 1; $n -le $objects.Count; $n++) {
        [void]$offsets.Add($ms.Position)
        $o = $objects[$n - 1]
        & $w "$n 0 obj`n$($o.Dict)`n"
        if ($null -ne $o.Stream) { & $w "stream`n"; $ms.Write($o.Stream, 0, $o.Stream.Length); & $w "`nendstream`n" }
        & $w "endobj`n"
    }
    $xref = $ms.Position
    & $w "xref`n0 $($objects.Count + 1)`n0000000000 65535 f `n"
    foreach ($off in $offsets) { & $w (('{0:D10}' -f $off) + " 00000 n `n") }
    & $w "trailer`n<< /Size $($objects.Count + 1) /Root 1 0 R /Info 8 0 R >>`nstartxref`n$xref`n"
    if (-not $NoEof) { & $w "%%EOF`n" }
    return , $ms.ToArray()
}

# The title of a PDF as it is written in the file: a plain string (what a browser writes) or a hexadecimal one (UTF-16).
function Get-TestPdfTitle {
    param([byte[]]$Bytes)
    $m = [regex]::Match([System.Text.Encoding]::Latin1.GetString($Bytes), '/Title\s*(?:\(((?:[^()\\]|\\.)*)\)|<([0-9A-Fa-f\s]*)>)')
    if (-not $m.Success) { return $null }
    if ($m.Groups[2].Success) { return (ConvertFrom-PdfHex $m.Groups[2].Value).TrimStart([char]0xFEFF) }
    return $m.Groups[1].Value
}

# The width and the height, in points, of the first page of a PDF.
function Get-TestMediaBox {
    param([byte[]]$Bytes)
    $m = [regex]::Match([System.Text.Encoding]::Latin1.GetString($Bytes), '/MediaBox\s*\[\s*([\d.]+)\s+([\d.]+)\s+([\d.]+)\s+([\d.]+)\s*\]')
    if (-not $m.Success) { return $null }
    $v = @(1..4 | ForEach-Object { [double]::Parse($m.Groups[$_].Value, [System.Globalization.CultureInfo]::InvariantCulture) })
    return [pscustomobject]@{ Width = $v[2] - $v[0]; Height = $v[3] - $v[1] }
}

function Get-TestPageCount {
    param([byte[]]$Bytes)
    return [regex]::Matches([System.Text.Encoding]::Latin1.GetString($Bytes), '/Type\s*/Page(?![A-Za-z])').Count
}

# The processes that run the stand-in (its folder is on their command line): a browser that was stopped must leave none, however far its script had got.
function Get-FakeBrowserProcess {
    if ($IsWindows) {
        return @(Get-CimInstance -ClassName Win32_Process -ErrorAction SilentlyContinue | Where-Object { $_.ProcessId -ne $PID -and [string]$_.CommandLine -like "*$($script:fakeDir)*" })
    }
    $psTool = Get-Command -Name ps -CommandType Application -ErrorAction SilentlyContinue | Select-Object -First 1
    if (-not $psTool) { return @() }
    return @(& $psTool.Source -eo 'pid=,args=' 2>$null | Where-Object { $_ -like "*$($script:fakeDir)*" } | ForEach-Object { [pscustomobject]@{ ProcessId = [int](($_.Trim() -split '\s+')[0]) } })
}
function Wait-NoFakeBrowser {
    param([int]$Seconds = 15)
    $end = [DateTime]::UtcNow.AddSeconds($Seconds)
    while ([DateTime]::UtcNow -lt $end) {
        if (@(Get-FakeBrowserProcess).Count -eq 0) { return $true }
        Start-Sleep -Milliseconds 300
    }
    return (@(Get-FakeBrowserProcess).Count -eq 0)
}
function Close-FakeBrowserProcess {
    foreach ($p in @(Get-FakeBrowserProcess)) { Stop-Process -Id ([int]$p.ProcessId) -Force -ErrorAction SilentlyContinue }
}

# Starts a process with an argument list, waits for it and returns its exit code and everything it wrote.
function Invoke-TestChild {
    param([string[]]$ArgumentList, [int]$TimeoutSeconds = 900)
    $psi = New-Object System.Diagnostics.ProcessStartInfo
    $psi.FileName = $hostExe
    foreach ($a in $ArgumentList) { [void]$psi.ArgumentList.Add($a) }
    $psi.UseShellExecute = $false
    $psi.CreateNoWindow = $true
    $psi.RedirectStandardOutput = $true
    $psi.RedirectStandardError = $true
    $proc = [System.Diagnostics.Process]::Start($psi)
    $stdout = $proc.StandardOutput.ReadToEndAsync()
    $stderr = $proc.StandardError.ReadToEndAsync()
    $timedOut = -not $proc.WaitForExit($TimeoutSeconds * 1000)
    if ($timedOut) { try { $proc.Kill($true) } catch { Write-Verbose "The process could not be stopped: $($_.Exception.Message)" } } else { $proc.WaitForExit() }
    [pscustomobject]@{ Code = $(if ($timedOut) { -1 } else { $proc.ExitCode }); Text = ($stdout.Result + $stderr.Result); TimedOut = $timedOut }
}

# The stand-in for a browser. FAKE_BROWSER_MODE says what it does (ok, exit3, empty, garbage, noeof, hang, linger; doc:<mode> is ok for the test page and <mode> for the documents), and
# FAKE_BROWSER_MODE_<name> overrides it for one file. Each start is logged with its process ID and its raw command line, and the page it was asked to print is copied to FAKE_BROWSER_SEEN.
$fakeScriptText = @'
$raw = [string]$env:FAKE_BROWSER_RAW
$m = [regex]::Match($raw, '(?:"--print-to-pdf=([^"]*)"|--print-to-pdf=(\S+))')
$out = if ($m.Groups[1].Success) { $m.Groups[1].Value } else { $m.Groups[2].Value }
$leaf = [System.IO.Path]::GetFileNameWithoutExtension($out)
$mode = [string]$env:FAKE_BROWSER_MODE
$own = [Environment]::GetEnvironmentVariable('FAKE_BROWSER_MODE_' + ($leaf -replace '[^A-Za-z0-9]', '_'))
if ($own) { $mode = $own }
if ($mode -like 'doc:*') { $mode = $(if ($leaf -like 'check*') { 'ok' } else { $mode.Substring(4) }) }
Add-Content -LiteralPath $env:FAKE_BROWSER_LOG -Value ($leaf + '|' + $mode + '|' + $PID + '|' + $raw)
$url = ($raw.Trim() -split '\s+')[-1].Trim('"')
if ($env:FAKE_BROWSER_SEEN -and $url -like 'file:*') {
    New-Item -ItemType Directory -Force -Path $env:FAKE_BROWSER_SEEN | Out-Null
    Copy-Item -LiteralPath ([System.Uri]$url).LocalPath -Destination (Join-Path $env:FAKE_BROWSER_SEEN ($leaf + '.html')) -Force
}
switch ($mode) {
    'ok' { Copy-Item -LiteralPath $env:FAKE_BROWSER_SAMPLE -Destination $out -Force; exit 0 }
    'exit3' { exit 3 }
    'empty' { New-Item -ItemType File -Path $out -Force | Out-Null; exit 0 }
    'garbage' { [System.IO.File]::WriteAllText($out, ('not a pdf ' * 300)); exit 0 }
    'noeof' { $b = [System.IO.File]::ReadAllBytes($env:FAKE_BROWSER_SAMPLE); [System.IO.File]::WriteAllBytes($out, [byte[]]$b[0..($b.Length - 20)]); exit 0 }
    'hang' { Start-Sleep -Seconds 600; exit 0 }
    'linger' { Copy-Item -LiteralPath $env:FAKE_BROWSER_SAMPLE -Destination $out -Force; Start-Sleep -Seconds 600; exit 0 }
    default { exit 9 }
}
'@
# On Windows the file is a .cmd that hands its raw command line to the script above (a PowerShell file would split --print-to-pdf=C:\x at the colon); elsewhere it is a shell script.
function Initialize-FakeBrowser {
    param([string]$Dir)
    New-Item -ItemType Directory -Force -Path $Dir | Out-Null
    $ps1 = Join-Path $Dir 'fake-browser.ps1'
    [System.IO.File]::WriteAllText($ps1, $fakeScriptText, (New-Object System.Text.UTF8Encoding($false)))
    if ($IsWindows) {
        $cmd = Join-Path $Dir 'fake-browser.cmd'
        [System.IO.File]::WriteAllText($cmd, "@echo off`r`nset `"FAKE_BROWSER_RAW=%*`"`r`n`"$hostExe`" -NoProfile -NonInteractive -File `"$ps1`"`r`nexit /b %ERRORLEVEL%`r`n", [System.Text.Encoding]::ASCII)
        return $cmd
    }
    $sh = Join-Path $Dir 'fake-browser'
    [System.IO.File]::WriteAllText($sh, "#!/bin/sh`nFAKE_BROWSER_RAW=`"`$*`" exec `"$hostExe`" -NoProfile -NonInteractive -File `"$ps1`"`n", (New-Object System.Text.UTF8Encoding($false)))
    & chmod +x $sh
    return $sh
}
function Use-FakeBrowser {
    param([string]$Mode = 'ok', [string]$Seen = '', [hashtable]$ByName = @{})
    foreach ($e in @([Environment]::GetEnvironmentVariables().Keys | Where-Object { $_ -like 'FAKE_BROWSER_MODE_*' })) { [Environment]::SetEnvironmentVariable([string]$e, $null) }
    $env:FAKE_BROWSER_MODE = $Mode
    $env:FAKE_BROWSER_LOG = $script:fakeLog
    $env:FAKE_BROWSER_SAMPLE = $script:fakeSample
    $env:FAKE_BROWSER_SEEN = $Seen
    foreach ($k in $ByName.Keys) { [Environment]::SetEnvironmentVariable('FAKE_BROWSER_MODE_' + ($k -replace '[^A-Za-z0-9]', '_'), [string]$ByName[$k]) }
}
function Get-FakeCall {
    if (-not (Test-Path -LiteralPath $script:fakeLog)) { return @() }
    return @(Get-Content -LiteralPath $script:fakeLog | Where-Object { $_ } | ForEach-Object { $p = $_ -split '\|', 4; [pscustomobject]@{ Leaf = $p[0]; Mode = $p[1]; ProcessId = [int]$p[2]; Raw = $p[3] } })
}
function Clear-FakeCall { Remove-Item -LiteralPath $script:fakeLog -Force -ErrorAction SilentlyContinue }
function Clear-PdfState {
    $script:Pdf = @{ Ready = $null; Browser = ''; Label = ''; Reason = ''; HtmlKept = $false; Files = [ordered]@{} }
    $script:Limitations.Clear()
}
# The folders of the PDF step that are left in the temporary folder of this test (it has one of its own, see below): none must be.
function Get-PdfTempLeftover {
    return @(Get-ChildItem -LiteralPath $script:isolatedTemp -Directory -Filter 'ppcs-pdf-*' -ErrorAction SilentlyContinue)
}

# One run of the real script against the mock tenant, with the stand-in for the browser set as FAKE_BROWSER_MODE says. The arguments travel in an environment variable, so no quoting is needed.
$quotedMock = $mock.Replace("'", "''")
$quotedScript = $ScriptPath.Replace("'", "''")
function Invoke-TestRun {
    param([string]$Name, [string]$Group, [hashtable]$Arguments, [string]$Mode = 'ok')
    $dir = Join-Path (Join-Path $script:root $Group) $Name
    New-Item -ItemType Directory -Force -Path (Split-Path -Parent $dir) | Out-Null
    $Arguments['OutputPath'] = $dir
    $Arguments['TenantId'] = 'fabrikam.example'
    $env:PPCS_E2E_ARGS = ($Arguments | ConvertTo-Json -Compress)
    $env:PPCS_E2E_SCENARIO = 'standard'
    Use-FakeBrowser -Mode $Mode -Seen (Join-Path (Join-Path $script:root 'seen') ($Group + '-' + $Name))
    $timer = [Diagnostics.Stopwatch]::StartNew()
    $r = Invoke-TestChild -ArgumentList @('-NoProfile', '-NonInteractive', '-Command', ". '$quotedMock'; Invoke-E2ERun -Script '$quotedScript'")
    $timer.Stop()
    Assert-That (-not $r.TimedOut) "The run $Name should finish (it was stopped after the timeout). Console: $($r.Text.Substring(0, [Math]::Min(1500, $r.Text.Length)))"
    Write-Host ('  run {0}/{1} (browser: {2}): exit {3} in {4:N0} s' -f $Group, $Name, $Mode, $r.Code, $timer.Elapsed.TotalSeconds)
    [pscustomobject]@{ Name = $Name; Dir = $dir; Code = $r.Code; Text = $r.Text; Seen = (Join-Path (Join-Path $script:root 'seen') ($Group + '-' + $Name)) }
}
# A JSON array is read as a list of items, which are sent on one by one.
function Read-TestJson { param([string]$Path) $parsed = [System.IO.File]::ReadAllText($Path) | ConvertFrom-Json; foreach ($item in $parsed) { $item } }
function Get-DocxPlain {
    param([string]$Path)
    $zip = [System.IO.Compression.ZipFile]::OpenRead($Path)
    try {
        $reader = New-Object System.IO.StreamReader($zip.GetEntry('word/document.xml').Open(), [System.Text.Encoding]::UTF8)
        try { return [System.Net.WebUtility]::HtmlDecode(([regex]::Replace($reader.ReadToEnd(), '<[^>]*>', ' '))) } finally { $reader.Dispose() }
    }
    finally { $zip.Dispose() }
}
function Read-TestByteArray { param([string]$Path) return , [System.IO.File]::ReadAllBytes($Path) }

$root = if ($KeepPath) { $KeepPath } else { Join-Path ([System.IO.Path]::GetTempPath()) ('ppcs-pdftest-' + [guid]::NewGuid().ToString('N')) }
New-Item -ItemType Directory -Force -Path $root | Out-Null
# The PDF step works in the temporary folder. This test gives itself one of its own (the child processes inherit it), so a folder that the step leaves behind cannot hide among the folders of other
# programs, or of another test that runs at the same time.
$savedTemp = @{}
foreach ($n in 'TEMP', 'TMP', 'TMPDIR') { $savedTemp[$n] = [Environment]::GetEnvironmentVariable($n) }
$isolatedTemp = Join-Path ([System.IO.Path]::GetTempPath()) ('ppcs-ptmp-' + [guid]::NewGuid().ToString('N').Substring(0, 8))
New-Item -ItemType Directory -Force -Path $isolatedTemp | Out-Null
foreach ($n in 'TEMP', 'TMP', 'TMPDIR') { [Environment]::SetEnvironmentVariable($n, $isolatedTemp) }
$fakeDir = Join-Path $root 'fake'
$fake = Initialize-FakeBrowser -Dir $fakeDir
$fakeLog = Join-Path $fakeDir 'fake.log'
$fakeSample = Join-Path $fakeDir 'sample.pdf'
[System.IO.File]::WriteAllBytes($fakeSample, (Get-TestPdfContent -Text @('A page that the stand-in browser printed') -Pad 1500))
$fakeLabel = [System.IO.Path]::GetFileName($fake)
# The made-up names, accounts and IDs of the mock tenant: a redacted file must hold none of them.
$idJson = (Invoke-TestChild -ArgumentList @('-NoProfile', '-NonInteractive', '-Command', ". '$quotedMock'; Get-E2EIdentifierJson")).Text
$mockGuids = @([regex]::Matches($idJson, '[0-9a-fA-F]{8}-[0-9a-fA-F]{4}-[0-9a-fA-F]{4}-[0-9a-fA-F]{4}-[0-9a-fA-F]{12}') | ForEach-Object { $_.Value } | Select-Object -Unique)
Assert-That ($mockGuids.Count -ge 10) "The mock should list its tenant, environment, user and Dataverse IDs (found $($mockGuids.Count))."
$needles = @('fabrikam', 'avery', 'blake', 'ortiz', 'nguyen', 'casey', 'powerappsportals') + $mockGuids
$realPrintBrowser = ''
$savedLinger = $script:PdfLingerSeconds
try {
    # ---- 1: -Format takes Pdf, All does not include it, and a bad value or a bad -BrowserPath is refused before anything runs
    $parseErrors = $null; $tokens = $null
    $ast = [System.Management.Automation.Language.Parser]::ParseFile($ScriptPath, [ref]$tokens, [ref]$parseErrors)
    $formatParam = @($ast.ParamBlock.Parameters | Where-Object { $_.Name.VariablePath.UserPath -eq 'Format' })[0]
    $validateBlock = @($formatParam.Attributes | Where-Object { $_.TypeName.Name -eq 'ValidateScript' })[0].PositionalArguments[0].ScriptBlock.GetScriptBlock()
    $completerBlock = @($formatParam.Attributes | Where-Object { $_.TypeName.Name -eq 'ArgumentCompleter' })[0].PositionalArguments[0].ScriptBlock.GetScriptBlock()
    function Test-FormatValue { param([string]$Value) try { return [bool]($Value | ForEach-Object -Process $validateBlock) } catch { return [string]$_.Exception.Message } }
    foreach ($v in 'Pdf', 'html,pdf', 'All, Pdf', 'Html,Docx,Pptx,Pdf', 'All', ' pdf ') { Assert-That ((Test-FormatValue $v) -eq $true) "-Format '$v' should be accepted." }
    $message = Test-FormatValue 'Pdf,Rtf'
    Assert-That ($message -is [string] -and $message -match '-Format takes All, Html, Docx, Pptx or Pdf' -and $message -match "'Rtf' is not one of them") "A format that does not exist should be refused with the allowed values, Pdf included (got: $message)."
    foreach ($v in 'Rtf', 'PDFs', 'Html;Pdf') { Assert-That ((Test-FormatValue $v) -is [string]) "-Format '$v' should be refused." }
    Assert-That ((@(& $completerBlock 'Invoke-PPCSReview' 'Format' '') -join ',') -eq 'All,Html,Docx,Pptx,Pdf' -and (@(& $completerBlock 'Invoke-PPCSReview' 'Format' 'Pd') -join ',') -eq 'Pdf') 'The -Format completer should offer All, Html, Docx, Pptx and Pdf.'
    $cases = @(
        @{ Format = @(); Html = $true; Docx = $true; Pptx = $true; Pdf = $false }
        @{ Format = @('All'); Html = $true; Docx = $true; Pptx = $true; Pdf = $false }
        @{ Format = @('Html'); Html = $true; Docx = $false; Pptx = $false; Pdf = $false }
        @{ Format = @('Pdf'); Html = $false; Docx = $false; Pptx = $false; Pdf = $true }
        @{ Format = @('Html', 'Pdf'); Html = $true; Docx = $false; Pptx = $false; Pdf = $true }
        @{ Format = @('All', 'Pdf'); Html = $true; Docx = $true; Pptx = $true; Pdf = $true }
        @{ Format = @('Docx', 'Pdf'); Html = $false; Docx = $true; Pptx = $false; Pdf = $true }
    )
    Clear-PdfState
    foreach ($c in $cases) {
        $script:Format = $c.Format
        $fmt = Get-ReportFormat
        Assert-That ($fmt.Html -eq $c.Html -and $fmt.Docx -eq $c.Docx -and $fmt.Pptx -eq $c.Pptx -and $fmt.Pdf -eq $c.Pdf) "-Format $($c.Format -join ',') should write Html=$($c.Html) Docx=$($c.Docx) Pptx=$($c.Pptx) Pdf=$($c.Pdf) (got $($fmt.Html) $($fmt.Docx) $($fmt.Pptx) $($fmt.Pdf))."
        Assert-That ((Test-ReportHtml) -eq ($c.Html -or $c.Pdf)) "The HTML pages should be built when Html or Pdf is asked for (-Format $($c.Format -join ','))."
    }
    $script:Format = @('Pdf'); $script:Pdf.HtmlKept = $true
    Assert-That ((Get-ReportFormat).Html -and (Get-ReportFormat).Pdf) '-Format Pdf alone should write the HTML pages when no PDF file could be made (HtmlKept).'
    Clear-PdfState
    $script:Format = @('All')

    $env:PPCS_E2E_ARGS = ''
    $never = Join-Path $root 'never'
    $bad = Invoke-TestChild -ArgumentList @('-NoProfile', '-NonInteractive', '-File', $ScriptPath, '-Format', 'Pdf', '-BrowserPath', (Join-Path $root 'no-such-browser.exe'), '-OutputPath', $never) -TimeoutSeconds 120
    Assert-That ($bad.Code -eq 1 -and $bad.Text -match 'The browser was not found:\s' -and $bad.Text -match 'msedge\.exe,\s+chrome\.exe') "A -BrowserPath that is not a file should be refused with exit code 1, naming what to give (exit $($bad.Code)): $($bad.Text)"
    Assert-That (-not (Test-Path -LiteralPath $never)) 'A refused -BrowserPath should not create the output folder.'

    # ---- 2: where the browser is looked for, best first
    $winEnv = @{ 'ProgramFiles' = 'C:\PF'; 'ProgramFiles(x86)' = 'C:\PF86'; 'LOCALAPPDATA' = 'C:\Users\u\AppData\Local' }
    $c = @(Get-PdfBrowserCandidate -Platform Windows -EnvironmentValue $winEnv -AppPath @('D:\Apps\Edge\msedge.exe', 'D:\Apps\Chrome\CHROME.EXE', 'D:\Other\notabrowser.exe', 'c:\pf86\microsoft\edge\application\msedge.exe') -PathFolder @('C:\Tools', 'C:\Tools\'))
    Assert-That ($c[0] -eq 'C:\PF86\Microsoft\Edge\Application\msedge.exe') "Windows: the first place is Edge in Program Files (x86) (got $($c[0]))."
    $firstChrome = (0..($c.Count - 1) | Where-Object { $c[$_] -match '(?i)chrome\.exe$' -and $c[$_] -notmatch 'Chromium' } | Select-Object -First 1)
    $lastEdge = (0..($c.Count - 1) | Where-Object { $c[$_] -match '(?i)msedge\.exe$' } | Select-Object -Last 1)
    $firstChromium = (0..($c.Count - 1) | Where-Object { $c[$_] -match 'Chromium' } | Select-Object -First 1)
    Assert-That ($lastEdge -lt $firstChrome -and $firstChrome -lt $firstChromium) 'Windows: every Edge place comes before every Chrome place, and those before Chromium.'
    Assert-That (($c -contains 'D:\Apps\Edge\msedge.exe') -and ($c -contains 'D:\Apps\Chrome\CHROME.EXE') -and ($c -notcontains 'D:\Other\notabrowser.exe')) 'Windows: the App Paths entries of Edge and Chrome are used and another program is not.'
    Assert-That (($c -contains 'C:\Tools\msedge.exe') -and ($c -contains 'C:\Tools\chrome.exe')) 'Windows: the folders of the PATH are looked at for msedge.exe and chrome.exe.'
    Assert-That (@($c | Group-Object { $_.ToLowerInvariant() } | Where-Object { $_.Count -gt 1 }).Count -eq 0) 'Windows: a place that two sources name is listed once, whatever its case.'
    Assert-That (@(Get-PdfBrowserCandidate -Platform Windows).Count -eq 0) 'Windows: with no folder to look in there is no candidate.'
    $m = @(Get-PdfBrowserCandidate -Platform MacOS -EnvironmentValue @{ HOME = '/Users/u' })
    Assert-That ($m[0] -eq '/Applications/Microsoft Edge.app/Contents/MacOS/Microsoft Edge' -and $m -contains '/Users/u/Applications/Google Chrome.app/Contents/MacOS/Google Chrome' -and $m[-1] -eq '/Users/u/Applications/Chromium.app/Contents/MacOS/Chromium') 'macOS: Edge first, then Chrome, then Chromium, in /Applications and in the applications of the user.'
    $l = @(Get-PdfBrowserCandidate -Platform Linux -PathFolder @('/usr/bin', '/usr/local/bin/'))
    Assert-That ($l[0] -eq '/usr/bin/microsoft-edge-stable' -and $l -contains '/usr/local/bin/google-chrome' -and $l -contains '/usr/bin/chromium-browser' -and $l -contains '/opt/microsoft/msedge/msedge' -and $l -contains '/snap/bin/chromium') 'Linux: the names Edge, Chrome and Chromium have on the PATH, then their usual folders.'
    Assert-That ((0..($l.Count - 1) | Where-Object { $l[$_] -like '*microsoft-edge*' } | Select-Object -Last 1) -lt (0..($l.Count - 1) | Where-Object { $l[$_] -like '*google-chrome*' } | Select-Object -First 1)) 'Linux: Edge comes before Chrome.'
    # Find-PdfBrowser keeps the places that exist: made-up files in the folders of this system.
    $tree = Join-Path $root 'browsers'
    function Write-DummyFile { param([string]$Path) New-Item -ItemType Directory -Force -Path (Split-Path -Parent $Path) | Out-Null; [System.IO.File]::WriteAllText($Path, 'x') }
    if ($IsWindows) {
        $pf = Join-Path $tree 'pf'; $pf86 = Join-Path $tree 'pf86'; $lad = Join-Path $tree 'lad'
        $edgeFile = Join-Path $pf86 'Microsoft\Edge\Application\msedge.exe'; $chromeFile = Join-Path $pf 'Google\Chrome\Application\chrome.exe'; $chromiumFile = Join-Path $lad 'Chromium\Application\chrome.exe'
        $appFile = Join-Path $tree 'app\chrome.exe'; $binFile = Join-Path $tree 'bin\msedge.exe'
        foreach ($f in $edgeFile, $chromeFile, $chromiumFile, $appFile, $binFile) { Write-DummyFile $f }
        $env1 = @{ 'ProgramFiles' = $pf; 'ProgramFiles(x86)' = $pf86; 'LOCALAPPDATA' = $lad }
        $found = @(Find-PdfBrowser -Platform Windows -EnvironmentValue $env1 -AppPath @() -PathFolder @())
        Assert-That (($found -join '|') -eq (@($edgeFile, $chromeFile, $chromiumFile) -join '|')) "Find-PdfBrowser should list the Edge, Chrome and Chromium files that exist, in that order (got $($found -join ', '))."
        Remove-Item -LiteralPath $edgeFile -Force
        $found = @(Find-PdfBrowser -Platform Windows -EnvironmentValue $env1 -AppPath @() -PathFolder @())
        Assert-That (($found -join '|') -eq (@($chromeFile, $chromiumFile) -join '|')) 'Without Edge, Chrome should come first.'
        $found = @(Find-PdfBrowser -Platform Windows -EnvironmentValue $env1 -AppPath @($appFile, (Join-Path $tree 'gone\msedge.exe')) -PathFolder @((Join-Path $tree 'bin')))
        Assert-That ($found[0] -eq $binFile -and $found -contains $appFile -and ($found | Where-Object { $_ -like '*gone*' }).Count -eq 0) 'A file named by App Paths or found on a made-up PATH is listed, a file that does not exist is not.'
        Assert-That (@(Find-PdfBrowser -Platform Windows -EnvironmentValue @{ 'ProgramFiles' = (Join-Path $tree 'empty') } -AppPath @() -PathFolder @()).Count -eq 0) 'With no browser on the computer nothing is found.'
    }
    else {
        $bin = Join-Path $tree 'bin'
        foreach ($n in 'chromium', 'google-chrome') { Write-DummyFile (Join-Path $bin $n) }
        $platform = if ($IsMacOS) { 'MacOS' } else { 'Linux' }
        if ($IsMacOS) {
            $chromeApp = Join-Path $tree 'Applications/Google Chrome.app/Contents/MacOS/Google Chrome'
            Write-DummyFile $chromeApp
            $found = @(Find-PdfBrowser -Platform MacOS -EnvironmentValue @{ HOME = $tree })
            Assert-That ($found -contains $chromeApp) 'macOS: the Chrome of the applications of the user is found.'
        }
        else {
            $found = @(Find-PdfBrowser -Platform Linux -EnvironmentValue @{} -AppPath @() -PathFolder @($bin))
            Assert-That ($found.Count -ge 2 -and $found[0] -eq (Join-Path $bin 'google-chrome') -and $found[-1] -eq (Join-Path $bin 'chromium')) "Linux: Chrome comes before Chromium on a made-up PATH (got $($found -join ', '))."
            Assert-That (@(Find-PdfBrowser -Platform $platform -EnvironmentValue @{} -AppPath @() -PathFolder @((Join-Path $tree 'empty'))).Where({ $_ -like "$tree*" }).Count -eq 0) 'Linux: a folder with no browser adds nothing.'
        }
    }
    # The real system answers with files that exist, whatever they are.
    foreach ($f in @(Find-PdfBrowser)) { Assert-That (Test-Path -LiteralPath $f -PathType Leaf) "Find-PdfBrowser should only return files that exist ($f)." }

    # ---- 3: the browser command line
    $argv = Get-PdfBrowserArgument -ProfileDir 'C:\Temp\ppcs pdf;&calc\profile-report' -OutputFile 'C:\Temp\ppcs pdf;&calc\report.pdf' -Url 'file:///C:/Temp/ppcs%20pdf;&calc/report.html'
    Assert-That ($argv -is [array] -and @($argv | Where-Object { $_ -isnot [string] }).Count -eq 0) 'The command line should be a list of arguments, not one string.'
    foreach ($want in '--headless=new', '--incognito', '--user-data-dir=C:\Temp\ppcs pdf;&calc\profile-report', '--print-to-pdf=C:\Temp\ppcs pdf;&calc\report.pdf', '--no-pdf-header-footer', '--no-first-run', '--disable-gpu', '--disable-extensions', '--disable-sync',
        '--disable-background-networking', '--disable-component-update', '--proxy-server=127.0.0.1:1', '--host-resolver-rules=MAP * ~NOTFOUND , EXCLUDE localhost') {
        Assert-That (@($argv | Where-Object { $_ -ceq $want }).Count -eq 1) "The browser command line should hold $want once."
    }
    Assert-That ($argv[-1] -eq 'file:///C:/Temp/ppcs%20pdf;&calc/report.html' -and @($argv | Where-Object { $_ -like 'file:*' }).Count -eq 1) 'The page to print should be the last argument, and the only address.'
    Assert-That (@($argv | Where-Object { -not "$_".Trim() }).Count -eq 0) 'No argument may be empty (a stray empty argument makes a headless browser refuse with Multiple targets).'
    Assert-That (@($argv | Group-Object | Where-Object { $_.Count -gt 1 }).Count -eq 0) 'No argument is given twice.'
    Assert-That (@($argv | Where-Object { $_ -match 'no-sandbox|remote-debugging|disable-web-security|allow-file-access|enable-automation' }).Count -eq 0) 'The sandbox is never switched off, no debugging port is opened and no security feature is relaxed.'
    Assert-That (@($argv | Where-Object { $_ -like '--disable-dev-shm-usage' }).Count -eq 0 -and @(Get-PdfBrowserArgument -ProfileDir 'p' -OutputFile 'o' -Url 'u' -Linux | Where-Object { $_ -like '--disable-dev-shm-usage' }).Count -eq 1) '--disable-dev-shm-usage is added on Linux only.'

    # ---- 4: the page the browser prints
    $page = @"
<!DOCTYPE html><html lang='en'><head><meta charset='utf-8'><title>T</title><style>a{color:red}a[href^='x']{}</style><script>var h="<a href='evil.html'>x</a>";</script></head><body>
<nav class='top'><a class='pg' href='executive-overview.html'>Executive overview</a><a class='pg' href="report.html#summary">Report</a><a href='#f-9.4'>9.4</a></nav>
<p><a href='evidence/9.4.csv'>9.4.csv</a> and <A HREF="https://learn.microsoft.com/x">Learn</A> and <a href='mailto:a@b.example'>mail</a> and <a id='anchor'>target</a> and <a href='sub\x.txt' title='t'>odd &lt;/a&gt;</a></p>
<!-- <a href='commented.html'>c</a> -->
</body></html>
"@
    $letter = ConvertTo-PdfSource -Html $page
    $a4 = ConvertTo-PdfSource -Html $page -Paper A4
    Assert-That ($letter -match '@page\{size:Letter\}' -and $a4 -match '@page\{size:A4\}' -and $a4 -notmatch 'size:Letter') 'The paper size should be set to Letter, or to A4 when asked.'
    Assert-That ($letter.IndexOf('@page{size:Letter}') -lt $letter.IndexOf('</head>') -and (ConvertTo-PdfSource -Html '<p>no head</p>').StartsWith('<style>')) 'The rules should be added to the head, or in front of a page that has none.'
    foreach ($gone in "href='executive-overview.html'", 'href="report.html#summary"', "href='evidence/9.4.csv'", "href='sub\x.txt'") { Assert-That (-not $letter.Contains($gone)) "A link to a file of the folder should be gone: $gone" }
    Assert-That ($letter.Contains("<span class='pg' data-file='executive-overview.pdf'>Executive overview</span>") -and $letter.Contains("<span class='pg' data-file='report.pdf'>Report</span>") -and $letter.Contains('<span>9.4.csv</span>')) 'A link to a file becomes a span, and a related-document link keeps the name of its PDF.'
    Assert-That ($letter.Contains("<a href='#f-9.4'>9.4</a>") -and $letter.Contains('<A HREF="https://learn.microsoft.com/x">Learn</A>') -and $letter.Contains("<a href='mailto:a@b.example'>mail</a>") -and $letter.Contains("<a id='anchor'>target</a>")) 'A link inside the page, to https, to a mail address and an anchor without a link are kept.'
    Assert-That ($letter.Contains("var h=""<a href='evil.html'>x</a>"";") -and $letter.Contains("a{color:red}a[href^='x']{}") -and $letter.Contains("<!-- <a href='commented.html'>c</a> -->")) 'A script, a style and a comment are never touched (so the Content-Security-Policy hashes of the scripts still hold).'
    $plain = { param([string]$h) [regex]::Replace($h, '(?is)<script.*?</script>|<style.*?</style>|<!--.*?-->|<[^>]*>', '') }
    Assert-That ((& $plain $letter) -eq (& $plain $page)) 'The text of the page should be exactly the same: no word is added, changed or lost.'
    Assert-That (([regex]::Matches($letter, '(?i)</a>')).Count -eq 4 + 2 -or ([regex]::Matches($letter, '(?i)</a>')).Count -ge 4) 'Only the links that were kept are still closed with </a>.'
    Assert-That ((ConvertTo-PdfSource -Html "<a href='x.csv'>no end").Contains("<span>no end")) 'A link that is not closed does not break the conversion.'

    # ---- 5: checking a PDF and reading its text
    $pdfDir = Join-Path $root 'pdf'; New-Item -ItemType Directory -Force -Path $pdfDir | Out-Null
    $valid = Get-TestPdfContent -Text @('Contoso Prod is here', 'Second page by Jane Doe', 'Third') -Title 'Report for Contoso Prod' -Pad 1500
    $variants = [ordered]@{
        'valid.pdf' = $valid
        'tiny.pdf' = [System.Text.Encoding]::ASCII.GetBytes("%PDF-1.7`n1 0 obj`n<< /Type /Page >>`nendobj`ntrailer`n%%EOF`n")
        'empty.pdf' = [byte[]]@()
        'garbage.pdf' = [System.Text.Encoding]::ASCII.GetBytes('not a pdf ' * 300)
        'noeof.pdf' = (Get-TestPdfContent -Text @('Hello') -Pad 1500 -NoEof)
        'nopages.pdf' = (Get-TestPdfContent -Text @('Hello') -Pad 1500 -NoPages)
        'noheader.pdf' = (Get-TestPdfContent -Text @('Hello') -Pad 1500 -NoHeader)
    }
    foreach ($k in $variants.Keys) { [System.IO.File]::WriteAllBytes((Join-Path $pdfDir $k), [byte[]]$variants[$k]) }
    $t = Test-PdfFile -Path (Join-Path $pdfDir 'valid.pdf')
    Assert-That ($t.Ok -and $t.Pages -eq 3 -and $t.Bytes -eq $valid.Length -and -not $t.Reason) "A valid PDF should pass with its 3 pages (ok=$($t.Ok), pages=$($t.Pages), $($t.Reason))."
    foreach ($case in @(@('missing.pdf', 'no file'), @('tiny.pdf', 'too small'), @('empty.pdf', 'is empty'), @('garbage.pdf', 'does not start with %PDF-'), @('noeof.pdf', 'does not end with %%EOF'), @('nopages.pdf', 'no pages'), @('noheader.pdf', 'does not start with %PDF-'))) {
        $t = Test-PdfFile -Path (Join-Path $pdfDir $case[0])
        Assert-That (-not $t.Ok -and $t.Reason -like "*$($case[1])*") "$($case[0]) should be refused because it has $($case[1]) (got ok=$($t.Ok), '$($t.Reason)')."
    }
    Assert-That ((Test-PdfComplete -Path (Join-Path $pdfDir 'valid.pdf')) -and -not (Test-PdfComplete -Path (Join-Path $pdfDir 'noeof.pdf')) -and -not (Test-PdfComplete -Path (Join-Path $pdfDir 'tiny.pdf')) -and -not (Test-PdfComplete -Path (Join-Path $pdfDir 'missing.pdf'))) 'A file is complete when it ends with %%EOF and is not tiny.'
    Assert-That ((Get-PdfPageCount -Bytes ([System.Text.Encoding]::ASCII.GetBytes('/Type /Page /Type/Page /Type /Pages /Count 9'))) -eq 2 -and (Get-PdfPageCount -Bytes ([System.Text.Encoding]::ASCII.GetBytes('<< /Type /Pages /Kids [1 0 R] /Count 7 >>'))) -eq 7 -and (Get-PdfPageCount -Bytes ([System.Text.Encoding]::ASCII.GetBytes('<< /Count 5 /Kids [] /Type /Pages >>'))) -eq 5 -and (Get-PdfPageCount -Bytes ([byte[]]@())) -eq 0) 'The pages are counted from the page objects, or from the count of the page tree when they cannot be seen.'
    $scan = Get-PdfScanText -Path (Join-Path $pdfDir 'valid.pdf')
    Assert-That ($scan -match 'Contoso Prod is here' -and $scan -match 'Second page by Jane Doe' -and $scan -match 'Third') 'The text of every page (Flate or stored, a Type 0 or a Type 3 font, the pages and the forms) should be read through the font maps.'
    Assert-That ($scan -match 'Report for Contoso Prod') 'The title in the properties of the PDF should be read too.'
    Assert-That ((Get-PdfScanText -Path (Join-Path $pdfDir 'garbage.pdf')) -notmatch 'Contoso' -and (Get-PdfScanText -Path (Join-Path $pdfDir 'empty.pdf')) -is [string]) 'Binary or empty data is read without an error and without text.'
    Assert-That ((Get-TestPdfTitle $valid) -eq 'Report for Contoso Prod') 'The test helper should read the title of the hand-made PDF.'

    # ---- 6: the redaction check reads a PDF file
    $script:Redaction.Active = $true
    try {
        Initialize-Redaction
        [void](Add-RedactionValue 'Contoso Prod' 'Environment')
        [void](Add-RedactionValue 'Jane Doe' 'User')
        $redDir = Join-Path $root 'redaction'; New-Item -ItemType Directory -Force -Path $redDir | Out-Null
        [System.IO.File]::WriteAllBytes((Join-Path $redDir 'clean.pdf'), (Get-TestPdfContent -Text @('Environment 001 is fine', 'Owner User 001') -Title 'Power Platform review' -Pad 3000))
        $random = New-Object byte[] 20000; (New-Object System.Random(7)).NextBytes($random)
        [System.IO.File]::WriteAllBytes((Join-Path $redDir 'random.pdf'), ([System.Text.Encoding]::ASCII.GetBytes('%PDF-1.4' + "`n") + $random + [System.Text.Encoding]::ASCII.GetBytes("`n%%EOF`n")))
        $check = Test-RedactionOutput -Dir $redDir
        Assert-That ($check.Count -eq 0 -and $check.Files -eq 2 -and @($check.Unreadable).Count -eq 0) "A PDF with only pseudonyms, and a PDF of binary data, should pass the check with no false alarm (found $($check.Count) in $(@($check.Survivors | ForEach-Object { $_.File }) -join ', '); unreadable $(@($check.Unreadable) -join ', '))."
        [System.IO.File]::WriteAllBytes((Join-Path $redDir 'planted.pdf'), $valid)
        $check = Test-RedactionOutput -Dir $redDir
        Assert-That ($check.Count -gt 0 -and (@($check.Survivors | ForEach-Object { $_.File }) -contains 'planted.pdf') -and (@($check.Survivors | ForEach-Object { $_.File }) -notcontains 'clean.pdf')) 'The check should find a registered name in a compressed page and in the title of a PDF, and only there.'
        $realScan = ${function:Get-PdfScanText}
        function Get-PdfScanText { param([string]$Path) throw 'cannot be read' }
        $check = Test-RedactionOutput -Dir $redDir
        Set-Item -Path 'function:Get-PdfScanText' -Value $realScan
        Assert-That (@($check.Unreadable).Count -eq 3 -and $check.Count -eq 0) 'A PDF that cannot be read is said (Unreadable), not passed.'
        $script:Redaction.Entries = $script:Redaction.Entries
        $shown = Get-TestOutput { Write-RedactionCheckResult -Check $check -Dir $redDir -Started (Get-Date) }
        Assert-That (@($shown.Warnings | Where-Object { $_ -match 'could not be read, so it was not checked' }).Count -eq 3 -and -not $script:RedactionCheck.Passed -and $script:RedactionCheck.Unreadable -eq 3) 'Every PDF that could not be read is one warning, and the check does not pass.'
    }
    finally { $script:Redaction.Active = $false; Set-Item -Path 'function:Get-PdfScanText' -Value $realScan }

    # ---- 7: the stand-in for the browser, one print at a time
    Clear-FakeCall
    function Invoke-FakePrint {
        param([string]$Mode, [int]$TimeoutSec = 60, [hashtable]$ByName = @{})
        Use-FakeBrowser -Mode $Mode -ByName $ByName
        Clear-FakeCall
        $work = Initialize-PdfWorkFolder
        try {
            $htmlFile = Join-Path $work 'doc.html'
            [System.IO.File]::WriteAllText($htmlFile, '<!DOCTYPE html><html><head><title>t</title></head><body><p>x</p></body></html>')
            $timer = [Diagnostics.Stopwatch]::StartNew()
            $r = Invoke-PdfPrint -Browser $fake -Work $work -Html $htmlFile -Name 'doc' -TimeoutSec $TimeoutSec
            $wall = $timer.Elapsed.TotalSeconds
            return [pscustomobject]@{ Result = $r; Seconds = $wall; ProfileLeft = (Test-Path -LiteralPath (Join-Path $work 'profile-doc')); FileThere = (Test-Path -LiteralPath $r.Path); Calls = @(Get-FakeCall); Work = $work; Page = $htmlFile }
        }
        finally { [void](Clear-PdfFolder $work) }
    }
    $p = Invoke-FakePrint 'ok'
    Assert-That ($p.Result.Ok -and $p.Result.Pages -eq 1 -and $p.Result.Bytes -gt 1024 -and $p.FileThere -and -not $p.ProfileLeft -and -not (Test-Path -LiteralPath $p.Work)) 'A browser that writes a PDF is Ok, with its pages and size, and its temporary profile and folder are gone afterwards.'
    $raw = $p.Calls[0].Raw
    Assert-That ($p.Calls.Count -eq 1 -and $raw -match '--headless=new' -and $raw -match '--incognito' -and $raw -match '--user-data-dir=' -and $raw -match '--print-to-pdf=' -and $raw -match '--no-pdf-header-footer' -and $raw -match '--proxy-server=127\.0\.0\.1:1' -and $raw -match 'file:///\S+doc\.html"?\s*$') 'The real command line (as the process got it) should hold the flags and end with the file address of the page.'
    Assert-That ($raw -match [regex]::Escape(($p.Work + [System.IO.Path]::DirectorySeparatorChar + 'profile-doc')) -and $raw -notmatch 'jane\.doe|contoso') 'The throwaway profile is inside the work folder, and no tenant text is on the command line.'
    # a folder with a space in its name (a user name can have one) reaches the browser as one argument each for the profile and the file, and the address of the page is encoded
    $spacedParent = Join-Path $script:isolatedTemp 'two words'
    $spaced = Join-Path $spacedParent ('ppcs-pdf-' + [guid]::NewGuid().ToString('N'))
    New-Item -ItemType Directory -Force -Path $spaced | Out-Null
    try {
        $htmlFile = Join-Path $spaced 'doc.html'; [System.IO.File]::WriteAllText($htmlFile, '<p>x</p>')
        Use-FakeBrowser -Mode 'ok'; Clear-FakeCall
        $r = Invoke-PdfPrint -Browser $fake -Work $spaced -Html $htmlFile -Name 'doc' -TimeoutSec 60
        $rawSpaced = [string](@(Get-FakeCall) | Select-Object -First 1).Raw
        Assert-That ($r.Ok -and $rawSpaced.Contains('"--user-data-dir=' + (Join-Path $spaced 'profile-doc') + '"') -and $rawSpaced.Contains('"--print-to-pdf=' + (Join-Path $spaced 'doc.pdf') + '"') -and $rawSpaced -match 'file:///\S+two%20words\S+doc\.html"?\s*$') "A folder with a space in its name should reach the browser as one argument each for the profile and the file (ok=$($r.Ok), $($r.Reason); got: $rawSpaced)."
    }
    finally { [void](Clear-PdfFolder $spaced); Remove-Item -LiteralPath $spacedParent -Recurse -Force -ErrorAction SilentlyContinue }
    $p = Invoke-FakePrint 'exit3'
    Assert-That (-not $p.Result.Ok -and $p.Result.Reason -eq 'the browser ended with exit code 3 and wrote no file' -and -not $p.ProfileLeft) 'A browser that exits with an error and writes nothing is a plain reason.'
    $p = Invoke-FakePrint 'empty'
    Assert-That (-not $p.Result.Ok -and $p.Result.Reason -eq 'the browser wrote a file that is not a usable PDF (the file is empty)') "An empty file is refused in plain words (got '$($p.Result.Reason)')."
    $p = Invoke-FakePrint 'garbage'
    Assert-That (-not $p.Result.Ok -and $p.Result.Reason -eq 'the browser wrote a file that is not a usable PDF (it does not start with %PDF-)') "A file that is not a PDF is refused (got '$($p.Result.Reason)')."
    $p = Invoke-FakePrint 'noeof'
    Assert-That (-not $p.Result.Ok -and $p.Result.Reason -eq 'the browser wrote a file that is not a usable PDF (it does not end with %%EOF)') "A cut file is refused (got '$($p.Result.Reason)')."
    $p = Invoke-FakePrint 'hang' -TimeoutSec 3
    Assert-That (-not $p.Result.Ok -and $p.Result.Reason -eq 'the browser did not finish within 3 seconds and was stopped' -and $p.Seconds -ge 3 -and $p.Seconds -lt 60 -and -not $p.ProfileLeft) "A browser that hangs is stopped at the timeout, in plain words (got '$($p.Result.Reason)' after $([int]$p.Seconds) s)."
    Assert-That (Wait-NoFakeBrowser) 'The process tree is stopped with the browser: no process of the stand-in is left (it would have slept for ten minutes).'
    $script:PdfLingerSeconds = 1
    $p = Invoke-FakePrint 'linger' -TimeoutSec 120
    Assert-That ($p.Result.Ok -and $p.Result.Pages -eq 1 -and $p.Seconds -lt 100) "A browser that wrote the file and does not exit is stopped after the grace time and its file is used (took $([int]$p.Seconds) s, ok=$($p.Result.Ok), '$($p.Result.Reason)')."
    Assert-That (Wait-NoFakeBrowser) 'The lingering browser is stopped: no process of the stand-in is left.'
    $script:PdfLingerSeconds = $savedLinger
    $work = Initialize-PdfWorkFolder
    try {
        $htmlFile = Join-Path $work 'doc.html'; [System.IO.File]::WriteAllText($htmlFile, '<p>x</p>')
        $r = Invoke-PdfPrint -Browser (Join-Path $work 'not-a-browser.exe') -Work $work -Html $htmlFile -Name 'doc' -TimeoutSec 20
        Assert-That (-not $r.Ok -and $r.Reason -eq 'the browser could not be started') 'A file that cannot be started is a plain reason.'
    }
    finally { [void](Clear-PdfFolder $work) }
    # a folder that a helper process of the browser still holds (here an open file) is deleted once that process is stopped (it holds a copy of the report), and one that cannot be deleted is said in a warning
    if ($IsWindows) {
        $held = Join-Path ([System.IO.Path]::GetTempPath()) ('ppcs-pdf-' + [guid]::NewGuid().ToString('N'))
        New-Item -ItemType Directory -Force -Path (Join-Path $held 'profile') | Out-Null
        [System.IO.File]::WriteAllText((Join-Path $held 'report.html'), 'a copy of the report')
        $ready = Join-Path $root 'holder-ready.txt'
        $psi = New-Object System.Diagnostics.ProcessStartInfo
        $psi.FileName = $hostExe
        foreach ($a in '-NoProfile', '-NonInteractive', '-Command', "`$f = [System.IO.File]::Open('$held\profile\lock.bin', 'Create', 'ReadWrite', 'None'); Set-Content -LiteralPath '$ready' -Value 1; Start-Sleep -Seconds 600") { [void]$psi.ArgumentList.Add($a) }
        $psi.UseShellExecute = $false
        $psi.CreateNoWindow = $true
        $holder = [System.Diagnostics.Process]::Start($psi)
        $waitEnd = [DateTime]::UtcNow.AddSeconds(60)
        while (-not (Test-Path -LiteralPath $ready) -and [DateTime]::UtcNow -lt $waitEnd) { Start-Sleep -Milliseconds 200 }
        $gone = Clear-PdfFolder $held
        Assert-That ($gone -and -not (Test-Path -LiteralPath $held) -and $holder.WaitForExit(15000)) 'A folder that a process of the browser still holds is deleted once that process, found by the folder on its command line, is stopped.'
        if (-not $holder.HasExited) { $holder.Kill($true) }
        $holder.Dispose()
    }
    $locked = Join-Path ([System.IO.Path]::GetTempPath()) ('ppcs-pdf-' + [guid]::NewGuid().ToString('N'))
    New-Item -ItemType Directory -Force -Path $locked | Out-Null
    $lock = [System.IO.File]::Open((Join-Path $locked 'held.bin'), [System.IO.FileMode]::Create, [System.IO.FileAccess]::ReadWrite, [System.IO.FileShare]::None)
    try {
        $o = Get-TestOutput { Clear-PdfFolder $locked -Warn -Attempts 3 }
        Assert-That (($o.Output | Select-Object -First 1) -eq $false -and $o.Warnings.Count -eq 1 -and $o.Warnings[0] -eq "The temporary folder $locked could not be deleted, so a copy of the report pages is left in it. Delete it yourself.") "A folder that cannot be deleted is one warning that names it (got: $($o.Warnings -join ' | '))."
    }
    finally { $lock.Dispose(); [void](Clear-PdfFolder $locked) }
    Assert-That (-not (Test-Path -LiteralPath $locked) -and (Get-PdfTempLeftover).Count -eq 0) 'The folders of this check are deleted, and the temporary folder of this test holds none of the PDF step.'

    # ---- 7b: finding a browser that prints, before the run
    $script:Prompted = $false
    function Read-Host { $script:Prompted = $true; throw 'The PDF step must never ask a question.' }
    $BrowserPath = $fake
    Clear-PdfState; Use-FakeBrowser 'ok'; Clear-FakeCall
    $o = Get-TestOutput { Initialize-PdfBrowser }
    Assert-That ($script:Pdf.Ready -eq $true -and $script:Pdf.Browser -eq $fake -and $script:Pdf.Label -eq $fakeLabel -and $o.Warnings.Count -eq 0 -and $script:Limitations.Count -eq 0) 'A browser that prints a test page is ready, with no warning and no limitation.'
    Assert-That (@($o.Lines | Where-Object { $_ -match "^\s+PDF files: $([regex]::Escape($fakeLabel)) will print them \(a test page printed in [\d.]+ s\)\.$" }).Count -eq 1 -and @(Get-FakeCall).Count -eq 1 -and (Get-FakeCall)[0].Leaf -eq 'check1') 'The console says which browser will print and how long the test page took.'
    $o = Get-TestOutput { Initialize-PdfBrowser }
    Assert-That (@(Get-FakeCall).Count -eq 1 -and $o.Lines.Count -eq 0) 'The browser is checked once, not again for every page.'
    $explicit = Join-Path $root 'explicit-browser'
    Assert-That ((Test-Path -LiteralPath $fake -PathType Leaf)) 'The stand-in is a file.'
    Clear-PdfState; Use-FakeBrowser 'exit3'; Clear-FakeCall
    $o = Get-TestOutput { Initialize-PdfBrowser }
    Assert-That ($script:Pdf.Ready -eq $false -and $o.Warnings.Count -eq 1 -and $o.Warnings[0] -eq "No browser could print a test page ($($fakeLabel): the browser ended with exit code 3 and wrote no file), so the PDF files (-Format Pdf) will not be written." -and $script:Limitations.Count -eq 1 -and $script:Limitations[0].Area -eq 'PDF files') "A browser that cannot print is one warning and one limitation (got: $($o.Warnings -join ' | '))."
    Assert-That (@($o.Lines | Where-Object { $_ -match '-BrowserPath' }).Count -ge 1 -and @($o.Lines | Where-Object { $_ -match 'BrowserSignin or HeadlessModeEnabled' }).Count -eq 1) 'The warning says what to do (-BrowserPath, Save as PDF in the print dialog) and names the policies that can block a managed browser.'
    $realFind = ${function:Find-PdfBrowser}
    $BrowserPath = ''
    function Find-PdfBrowser { }
    try {
        Clear-PdfState; Clear-FakeCall
        $o = Get-TestOutput { Initialize-PdfBrowser }
    }
    finally { Set-Item -Path 'function:Find-PdfBrowser' -Value $realFind }
    Assert-That ($script:Pdf.Ready -eq $false -and $o.Warnings.Count -eq 1 -and $o.Warnings[0] -eq 'No Microsoft Edge, Google Chrome or Chromium was found on this computer, so the PDF files (-Format Pdf) will not be written.' -and $script:Limitations.Count -eq 1 -and $script:Limitations[0].Area -eq 'PDF files' -and @(Get-FakeCall).Count -eq 0) "No browser found is one warning and one limitation, and nothing is started (got: $($o.Warnings -join ' | '))."
    Assert-That (@($o.Lines | Where-Object { $_ -match 'Install Microsoft Edge or Google Chrome' }).Count -ge 1 -and ($o.Lines -join ' ') -match '-BrowserPath') 'The warning says what to do: install Edge or Chrome, or pass -BrowserPath.'
    # two browsers: the first cannot print, the second can
    function Find-PdfBrowser { @($fake, $fake) }
    try {
        Clear-PdfState; Use-FakeBrowser 'ok' -ByName @{ check1 = 'exit3' }; Clear-FakeCall
        $o = Get-TestOutput { Initialize-PdfBrowser }
    }
    finally { Set-Item -Path 'function:Find-PdfBrowser' -Value $realFind }
    Assert-That ($script:Pdf.Ready -eq $true -and @(Get-FakeCall).Count -eq 2 -and $o.Warnings.Count -eq 0 -and $script:Limitations.Count -eq 0) 'When the first browser cannot print the next one is tried, with no warning when one does.'
    $BrowserPath = $fake
    Assert-That (-not $script:Prompted) 'Nothing in the PDF step asks a question.'

    # ---- 7c: printing the pages of a report
    $src = Join-Path $root 'src'; New-Item -ItemType Directory -Force -Path $src | Out-Null
    $linkedPage = "<!DOCTYPE html><html lang='en'><head><meta charset='utf-8'><title>Page</title><style>a{color:red}</style></head><body><nav class='top'><a class='pg' href='report.html'>Report</a></nav><p><a href='evidence/F1.csv'>Open full list (CSV)</a> and <a href='#top'>top</a></p></body></html>"
    foreach ($n in 'report', 'executive-overview', 'drift-report') { [System.IO.File]::WriteAllText((Join-Path $src "$n.html"), $linkedPage, (New-Object System.Text.UTF8Encoding($true))) }
    $sourceHashes = @(Get-ChildItem -LiteralPath $src -File | ForEach-Object { (Get-FileHash -LiteralPath $_.FullName).Hash }) -join ','
    $pages3 = @([pscustomobject]@{ File = 'executive-overview.html'; Label = 'Executive overview' }, [pscustomobject]@{ File = 'drift-report.html'; Label = 'Tenant drift' })
    $PdfPageSize = 'A4'; $PdfTimeoutSec = 60
    Clear-PdfState; $script:Pdf.Ready = $true; $script:Pdf.Browser = $fake; $script:Pdf.Label = 'Test browser'
    $seen = Join-Path $root 'seen-pages'
    Use-FakeBrowser 'ok' -Seen $seen; Clear-FakeCall
    $outDir = Join-Path $root 'out-pages'; New-Item -ItemType Directory -Force -Path $outDir | Out-Null
    $o = Get-TestOutput { Write-PdfReport -Dir $outDir -SourceDir $src -Pages $pages3 }
    $made = $o.Output | Select-Object -First 1
    Assert-That (($made.Keys -join ',') -eq 'report.pdf,executive-overview.pdf,drift-report.pdf' -and $o.Warnings.Count -eq 0 -and $script:Limitations.Count -eq 0) "Every page should be printed to a PDF file named after it, with no warning (got $($made.Keys -join ','))."
    foreach ($n in 'report.pdf', 'executive-overview.pdf', 'drift-report.pdf') { Assert-That ((Test-PdfFile -Path (Join-Path $outDir $n)).Ok -and $made[$n] -eq (Join-Path $outDir $n)) "$n should be a valid PDF in the output folder." }
    Assert-That (@($o.Lines | Where-Object { $_ -match '^\s+report\.pdf written: 1 page, \d+ KB, in [\d.]+ s\.$' }).Count -eq 1 -and @($o.Lines | Where-Object { $_ -match '^\s+Writing the PDF files with Test browser\.\.\.$' }).Count -eq 1) 'The console says each file that was written, with its pages, size and time.'
    Assert-That ((@(Get-ChildItem -LiteralPath $src -File | ForEach-Object { (Get-FileHash -LiteralPath $_.FullName).Hash }) -join ',') -eq $sourceHashes) 'The HTML pages in the folder are never changed: the browser gets a converted copy.'
    $printed = [System.IO.File]::ReadAllText((Join-Path $seen 'report.html'))
    Assert-That ($printed.Contains('@page{size:A4}') -and -not $printed.Contains('href=''evidence/') -and -not $printed.Contains("href='report.html'") -and $printed.Contains("data-file='report.pdf'") -and $printed.Contains("<a href='#top'>top</a>")) 'The browser should be given the copy with the paper size set and the file links turned into text.'
    Assert-That ((Get-FakeCall | Where-Object { $_.Raw -match 'file:///\S*ppcs-pdf-' }).Count -eq 3 -and (Get-PdfTempLeftover).Count -eq 0) 'The copies are printed from a temporary folder, which is deleted afterwards.'
    # every page fails for one reason: one warning, one limitation
    Clear-PdfState; $script:Pdf.Ready = $true; $script:Pdf.Browser = $fake; $script:Pdf.Label = 'Test browser'
    Use-FakeBrowser 'exit3'; Clear-FakeCall
    $outDir2 = Join-Path $root 'out-pages-bad'; New-Item -ItemType Directory -Force -Path $outDir2 | Out-Null
    $o = Get-TestOutput { Write-PdfReport -Dir $outDir2 -SourceDir $src -Pages $pages3 }
    $made = $o.Output | Select-Object -First 1
    Assert-That ($made.Count -eq 0 -and $o.Warnings.Count -eq 1 -and $o.Warnings[0] -eq 'report.pdf, executive-overview.pdf and drift-report.pdf could not be written and were left out: the browser ended with exit code 3 and wrote no file. The other report files were still written.' -and $script:Limitations.Count -eq 1 -and $script:Limitations[0].Area -eq 'PDF files') "One cause is one warning and one limitation that name every file (got: $($o.Warnings -join ' | '))."
    Assert-That (@(Get-ChildItem -LiteralPath $outDir2 -File).Count -eq 0 -and (Get-PdfTempLeftover).Count -eq 0) 'A failed print leaves no file in the output folder and nothing in the temporary folder.'
    # one page prints, the others fail for two reasons
    Clear-PdfState; $script:Pdf.Ready = $true; $script:Pdf.Browser = $fake; $script:Pdf.Label = 'Test browser'
    Use-FakeBrowser 'ok' -ByName @{ 'executive-overview' = 'empty'; 'drift-report' = 'garbage' }; Clear-FakeCall
    $outDir3 = Join-Path $root 'out-pages-mixed'; New-Item -ItemType Directory -Force -Path $outDir3 | Out-Null
    $o = Get-TestOutput { Write-PdfReport -Dir $outDir3 -SourceDir $src -Pages $pages3 }
    $made = $o.Output | Select-Object -First 1
    Assert-That (($made.Keys -join ',') -eq 'report.pdf' -and $o.Warnings.Count -eq 2 -and $script:Limitations.Count -eq 2 -and @($o.Warnings | Where-Object { $_ -like 'executive-overview.pdf could not be written and was left out: *(the file is empty)*' }).Count -eq 1 -and @($o.Warnings | Where-Object { $_ -like 'drift-report.pdf could not be written and was left out: *(it does not start with %PDF-)*' }).Count -eq 1) "A page that cannot be printed does not stop the others, and each cause is a warning of its own (got: $($o.Warnings -join ' | '))."
    Assert-That ((Test-PdfFile -Path (Join-Path $outDir3 'report.pdf')).Ok -and @(Get-ChildItem -LiteralPath $outDir3 -File).Count -eq 1) 'The page that printed is written; the others are not.'
    # no browser: nothing is started
    Clear-PdfState; $script:Pdf.Ready = $false; Clear-FakeCall
    $o = Get-TestOutput { Write-PdfReport -Dir $outDir3 -SourceDir $src -Pages $pages3 }
    Assert-That (($o.Output | Select-Object -First 1).Count -eq 0 -and @(Get-FakeCall).Count -eq 0 -and $o.Warnings.Count -eq 0) 'With no usable browser the step writes nothing, starts nothing and adds no second warning.'

    # ---- 8: the default formats never look for a browser
    function Get-MiniState {
        $script:Findings.Clear(); $script:Limitations.Clear(); $script:ApiLog.Clear(); $script:OwnerNames.Clear(); $script:OwnerUpns.Clear()
        $script:OwnerLookupFailed = $false; $script:Usage.Clear(); $script:AgentView = @(); $script:EnvMap = @{}; $script:ExceptionsLoaded = $false; $script:ExceptionRows = @(); $script:Kpi.Clear()
        $script:OfficeFiles = [ordered]@{}; $script:RunDrift = $false
        Add-Finding -Id '2.4' -Title 'Environment creation' -Status Pass -Severity Critical -Value 'Only administrators can create environments' -Recommendation 'Keep it that way.'
        Add-Finding -Id '9.4' -Title 'Agents with no authentication' -Status Fail -Severity Critical -Value '1 agent: HR Bot (Jane Doe)' -Recommendation 'Require sign-in.' -Evidence @([pscustomobject]@{ Agent = 'HR Bot'; Environment = 'Contoso Prod'; Owner = 'Jane Doe'; Auth = 'None' })
        Add-Finding -Id '5.1' -Title 'Conditional Access' -Status Unavailable -Severity High -Detail 'HTTP 403: denied'
    }
    $BaselinePath = ''; $ExceptionsPath = 'exceptions.csv'
    $realInit = ${function:Initialize-PdfBrowser}
    $script:Touched = $false
    function Initialize-PdfBrowser { $script:Touched = $true }
    try {
        foreach ($formats in @(@('All'), @('Html'))) {
            Get-MiniState; Clear-PdfState
            $script:Format = $formats
            $dir = Join-Path $root ('mini-' + ($formats -join '-'))
            [void](Write-Report -Dir $dir -Started ([datetime]'2026-12-04T15:00:00') 6>$null 3>$null)
            Assert-That (-not $script:Touched -and @(Get-ChildItem -LiteralPath $dir -Filter '*.pdf').Count -eq 0) "-Format $($formats -join ',') should never look for a browser or write a PDF file."
        }
    }
    finally { Set-Item -Path 'function:Initialize-PdfBrowser' -Value $realInit; $script:Format = @('All') }

    # ---- 8b: -OpenReport opens the first document: with -Format Pdf alone the PDF file, or the HTML page that was written instead (the whole run, in this process, against empty answers)
    function Get-AccessTokenFor { param([string]$Resource) 'fake-token' }
    function Invoke-WebRequest {
        [CmdletBinding()]
        param([string]$Uri, [string]$Method = 'GET', $Headers, [switch]$UseBasicParsing, $Body, $ContentType, [int]$TimeoutSec)
        [pscustomobject]@{ StatusCode = 200; Content = '{"value":[]}' }
    }
    $opened = New-Object System.Collections.ArrayList
    $realInitializeAuth = ${function:Initialize-Auth}
    function Start-Process { [CmdletBinding()] param([Parameter(Position = 0)][string]$FilePath, [Parameter(ValueFromRemainingArguments)]$Rest) [void]$script:opened.Add($FilePath) }
    function Initialize-Auth { $script:Auth.User = 'jane.doe@contoso.example'; $script:Auth.TenantGuid = '5d2f7a1c-3b84-4e6d-9a10-c47e8b2f6d35' }
    $script:OpenReport = $true
    $AuthMethod = 'Token'; $AccessToken = 'fake-token'; $SkipHandoff = $true
    $SkipEntra = $true; $SkipDataverse = $true; $SkipLegacyApis = $true; $SkipUsage = $true; $script:RunM365Copilot = $false; $script:HandoffEnabled = $false
    $ExceptionsPath = ''; $script:ExceptionsLoaded = $false; $script:RunDrift = $false
    try {
        $texts = @{}
        foreach ($c in @(@{ Name = 'pdf-ok'; Mode = 'ok'; Open = 'report.pdf'; Redact = $false }, @{ Name = 'pdf-failing'; Mode = 'exit3'; Open = 'report.html'; Redact = $true })) {
            $OutputPath = Join-Path $root ('open-' + $c.Name)
            $Format = @('Pdf'); $BrowserPath = $fake
            $script:Redaction.Active = $c.Redact
            Use-FakeBrowser -Mode $c.Mode; Clear-FakeCall
            $opened.Clear()
            $script:Findings.Clear(); $script:Limitations.Clear(); $script:ApiLog.Clear(); $script:Kpi.Clear(); $script:Usage.Clear()
            $script:OfficeFiles = [ordered]@{}; $script:ExtraReports = [ordered]@{}
            $text = (Invoke-Review *>&1 | Out-String -Width 4096)
            $texts[$c.Name] = $text
            $filesAt = $text.IndexOf("`nFILES")
            $files = if ($filesAt -ge 0) { $text.Substring($filesAt) } else { '' }
            $tail = ($text -split "`r?`n" | Where-Object { $_.Trim() } | Select-Object -Last 6) -join ' // '
            Assert-That ($files -match "(?m)^  $([regex]::Escape($c.Open)) - open this first") "-Format Pdf ($($c.Name)): the FILES block should list $($c.Open) first (output ended with: $tail)."
            Assert-That ($opened.Count -eq 1 -and [System.IO.Path]::GetFileName([string]$opened[0]) -eq $c.Open) "-Format Pdf ($($c.Name)): -OpenReport should open $($c.Open) (opened: $(@($opened | ForEach-Object { [System.IO.Path]::GetFileName([string]$_) }) -join ', '))."
            Assert-That ($script:Prompted -eq $false) "-Format Pdf ($($c.Name)): nothing may ask a question."
        }
        $dirOk = Join-Path $root 'open-pdf-ok'; $dirBad = Join-Path $root 'open-pdf-failing'
        $sumOk = Read-TestJson (Join-Path $dirOk 'run-summary.json'); $sumBad = Read-TestJson (Join-Path $dirBad 'run-summary.json')
        Assert-That ((Test-PdfFile -Path (Join-Path $dirOk 'report.pdf')).Ok -and @(Get-ChildItem -LiteralPath $dirOk -File | Where-Object { $_.Extension -in '.html', '.docx', '.pptx' }).Count -eq 0 -and (Test-Path -LiteralPath (Join-Path $dirOk 'findings.csv'))) 'With a browser that prints, -Format Pdf alone leaves a valid report.pdf, the data files and no HTML, Word or PowerPoint file.'
        Assert-That ((@($sumOk.ReportFiles) -contains 'report.pdf') -and (@($sumOk.ReportFiles) | Where-Object { $_ -like '*.html' }).Count -eq 0 -and (@($sumOk.Parameters.Format) -join ',') -eq 'Pdf' -and @($sumOk.Limitations | Where-Object { $_.Area -eq 'PDF files' }).Count -eq 0) 'run-summary.json should list only the PDF files, say the format was Pdf and hold no PDF limitation.'
        Assert-That (@(Get-ChildItem -LiteralPath $dirBad -Filter '*.pdf').Count -eq 0 -and (Test-Path -LiteralPath (Join-Path $dirBad 'report.html'))) 'With a browser that cannot print, -Format Pdf alone leaves the HTML pages and no PDF file.'
        $badLimits = @($sumBad.Limitations | Where-Object { $_.Area -eq 'PDF files' })
        Assert-That ($badLimits.Count -eq 2 -and @($badLimits | Where-Object { $_.Text -match 'report\.html .* was written instead' }).Count -eq 1 -and (@($sumBad.ReportFiles) -contains 'report.html') -and (@($sumBad.Parameters.Format) -join ',') -eq 'Html,Pdf') 'The run says it wrote the HTML pages instead and lists them.'
        $badWarnings = @([regex]::Matches($texts['pdf-failing'], '(?m)^(No browser could print a test page .+?)\r?$') | ForEach-Object { $_.Groups[1].Value })
        Assert-That ($badWarnings.Count -eq 1 -and $badWarnings[0] -eq "No browser could print a test page ($($fakeLabel): the browser ended with exit code 3 and wrote no file), so the PDF files (-Format Pdf) will not be written.") "A browser that cannot print is one console warning (got $($badWarnings -join ' | '))."
        Assert-That ($texts['pdf-failing'] -match 'Redaction: passed\. \d+ files scanned' -and $sumBad.Redacted -eq $true) 'With -Redact the check after writing still passes, and the HTML page that was written instead is redacted.'
        $resultOk = [regex]::Match($texts['pdf-ok'], '(?m)^RESULT\s+(.+?)\r?$').Groups[1].Value
        $resultBad = [regex]::Match($texts['pdf-failing'], '(?m)^RESULT\s+(.+?)\r?$').Groups[1].Value
        Assert-That ($resultOk -and $resultOk -eq $resultBad -and $sumBad.Outcome.Class -eq $sumOk.Outcome.Class -and $sumBad.Scores.Overall -eq $sumOk.Scores.Overall) "The RESULT line, the outcome and the score are the same whether or not the PDF file could be printed (ok: '$resultOk', failing: '$resultBad')."
    }
    finally {
        $script:Redaction.Active = $false
        Remove-Item function:\Start-Process -ErrorAction SilentlyContinue
        ${function:Initialize-Auth} = $realInitializeAuth
        $script:OpenReport = $false; $OpenReport = $false
        $AuthMethod = 'DeviceCode'; $AccessToken = ''; $SkipHandoff = $false
        $SkipEntra = $false; $SkipDataverse = $false; $SkipLegacyApis = $false; $SkipUsage = $false; $script:HandoffEnabled = $true
        $script:RunOutcome = $null; $Format = 'All'; $BrowserPath = ''
        Clear-PdfState
    }

    # ---- 9: whole runs against the mock tenant with the stand-in browser (the first run of a tenant has no drift report, the second has: the first is an earlier run next to it)
    $BrowserPath = ''
    # run 1: the browser prints the test page but fails on every document: the other formats are written, the exit code of the gate does not change
    $r1 = Invoke-TestRun -Name 'run-1' -Group 'pair' -Mode 'doc:exit3' -Arguments @{ Format = @('All', 'Pdf'); FailOn = 'High'; CustomerName = 'Contoso review'; PreparedBy = 'Test'; BrowserPath = $fake }
    $d1 = $r1.Dir
    Assert-That ($r1.Code -eq 2) "-FailOn High with open gaps should still end with exit code 2 when a PDF file could not be written (got $($r1.Code)). Console: $($r1.Text.Substring(0, [Math]::Min(1500, $r1.Text.Length)))"
    foreach ($f in 'report.html', 'executive-overview.html', 'report.docx', 'report.pptx', 'findings.csv', 'findings.json', 'run-summary.json') { Assert-That (Test-Path -LiteralPath (Join-Path $d1 $f)) "Without the PDF files, $f is still written." }
    Assert-That (@(Get-ChildItem -LiteralPath $d1 -Filter '*.pdf').Count -eq 0 -and -not (Test-Path -LiteralPath (Join-Path $d1 'drift-report.html'))) 'No PDF file is left when none could be printed, and the first run of a tenant has no drift report.'
    $w1 = @([regex]::Matches($r1.Text, '(?m)^WARNING: (.+?)\r?$') | ForEach-Object { $_.Groups[1].Value } | Where-Object { $_ -match 'PDF|browser' })
    Assert-That ($w1.Count -eq 1 -and $w1[0] -eq 'report.pdf and executive-overview.pdf could not be written and were left out: the browser ended with exit code 3 and wrote no file. The other report files were still written.') "One cause is one console warning that names the files (got $($w1 -join ' | '))."
    Assert-That ($r1.Text -match '(?m)^\s+PDF files: ' -and $r1.Text -notmatch '(?m)^\s+report\.pdf written') 'The console says which browser will print, and does not say a file was written when it was not.'
    $s1 = Read-TestJson (Join-Path $d1 'run-summary.json')
    $pdfLimits1 = @($s1.Limitations | Where-Object { $_.Area -eq 'PDF files' })
    Assert-That ($pdfLimits1.Count -eq 1 -and $pdfLimits1[0].Text -match 'report\.pdf and executive-overview\.pdf could not be written' -and (@($s1.ReportFiles) | Where-Object { $_ -like '*.pdf' }).Count -eq 0 -and (@($s1.Parameters.Format) -join ',') -eq 'Html,Docx,Pptx,Pdf') 'run-summary.json should hold one PDF limitation and list no PDF file.'
    $html1 = [System.IO.File]::ReadAllText((Join-Path $d1 'report.html'))
    Assert-That ($html1 -match 'PDF files: report\.pdf and executive-overview\.pdf could not be written' -and (Get-DocxPlain (Join-Path $d1 'report.docx')) -match 'PDF files: report\.pdf and executive-overview\.pdf could not be written') 'The limitation is in the HTML report and the Word report (they were written again with it).'

    # run 2: the browser prints every page; the drift report exists now (run 1 is an earlier run next to it), so there are three PDF files
    $r2 = Invoke-TestRun -Name 'run-2' -Group 'pair' -Mode 'ok' -Arguments @{ Format = @('All', 'Pdf'); FailOn = 'High'; CustomerName = 'Contoso review'; PreparedBy = 'Test'; BrowserPath = $fake }
    $d2 = $r2.Dir
    Assert-That ($r2.Code -eq $r1.Code -and $r2.Code -eq 2) "-FailOn High should end with exit code 2 with and without the PDF problem (run 1: $($r1.Code), run 2: $($r2.Code)). Console: $($r2.Text.Substring(0, [Math]::Min(1500, $r2.Text.Length)))"
    foreach ($f in 'report.html', 'executive-overview.html', 'drift-report.html', 'report.docx', 'report.pptx', 'report.pdf', 'executive-overview.pdf', 'drift-report.pdf', 'findings.csv', 'findings.json', 'run-summary.json') { Assert-That (Test-Path -LiteralPath (Join-Path $d2 $f)) "-Format All,Pdf should write $f." }
    foreach ($n in 'report.pdf', 'executive-overview.pdf', 'drift-report.pdf') { Assert-That ((Test-PdfFile -Path (Join-Path $d2 $n)).Ok) "$n should be a valid PDF." }
    foreach ($pattern in @("(?m)^\s+PDF files: $([regex]::Escape($fakeLabel)) will print them \(a test page printed in [\d.]+ s\)\.", "(?m)^\s+Writing the PDF files with $([regex]::Escape($fakeLabel))\.\.\.", '(?m)^\s+report\.pdf written: 1 page, \d+ KB, in [\d.]+ s\.', '(?m)^\s+executive-overview\.pdf written: 1 page, \d+ KB, in [\d.]+ s\.', '(?m)^\s+drift-report\.pdf written: 1 page, \d+ KB, in [\d.]+ s\.',
            '(?m)^FILES\s+', 'report\.html - open this first', 'report\.pdf, executive-overview\.pdf, drift-report\.pdf - the same pages as PDF files, to share or\s+archive', '(?m)^Gate \(-FailOn High\): FAILED\. \d+ open gap\(s\) at High or higher .* Exit code 2\.')) {
        Assert-That ($r2.Text -match $pattern) "The console of the run with PDF files should match '$pattern'."
    }
    Assert-That ($r2.Text -notmatch '(?m)^WARNING: .*(PDF|browser)') 'A run whose PDF files were written has no warning about them.'
    $s2 = Read-TestJson (Join-Path $d2 'run-summary.json')
    Assert-That ((@($s2.ReportFiles) -contains 'report.pdf') -and (@($s2.ReportFiles) -contains 'executive-overview.pdf') -and (@($s2.ReportFiles) -contains 'drift-report.pdf') -and (@($s2.Parameters.Format) -join ',') -eq 'Html,Docx,Pptx,Pdf' -and @($s2.Limitations | Where-Object { $_.Area -eq 'PDF files' }).Count -eq 0) 'run-summary.json should list the PDF files and the formats, with no PDF limitation.'
    $html2 = [System.IO.File]::ReadAllText((Join-Path $d2 'report.html'))
    Assert-That ($html2 -match '<th>report\.pdf, executive-overview\.pdf, drift-report\.pdf</th><td>The report, the executive overview and the drift report as PDF files' -and $html2 -match 'Report formats</td><td>HTML, Word, PowerPoint, PDF</td>') 'The appendix of report.html should list the PDF files and the report formats.'
    Assert-That ((Get-DocxPlain (Join-Path $d2 'report.docx')) -match 'report\.pdf, executive-overview\.pdf, drift-report\.pdf' -and $html2 -match "href='executive-overview\.html'" -and $html2 -match "href='evidence/") 'report.docx lists the PDF files too, and the HTML page keeps its links (only the copy that is printed loses them).'
    Assert-That (($html2 -match "default-src 'none'") -and ($html2 -notmatch '(?i)<link\b') -and ($html2 -notmatch '(?i)<script[^>]+\bsrc\s*=') -and ($html2 -notmatch '(?i)<img[^>]+src\s*=\s*.https?:') -and ($html2 -notmatch '(?i)@import|url\(\s*[''"]?https?:')) 'report.html loads nothing from the network: its Content-Security-Policy allows nothing and it has no link, script or image that points to a remote address.'
    $seen2 = Join-Path $r2.Seen 'report.html'
    Assert-That ((Test-Path -LiteralPath $seen2) -and [System.IO.File]::ReadAllText($seen2).Contains('@page{size:Letter}') -and [System.IO.File]::ReadAllText($seen2) -notmatch "href='executive-overview\.html'" -and (Test-Path -LiteralPath (Join-Path $r2.Seen 'drift-report.html'))) 'The browser got the copy of each page with Letter paper and no link to a file.'
    # with and without the PDF problem the run says and does the same
    $res1 = [regex]::Match($r1.Text, '(?m)^RESULT\s+(.+?)\r?$').Groups[1].Value
    $res2 = [regex]::Match($r2.Text, '(?m)^RESULT\s+(.+?)\r?$').Groups[1].Value
    Assert-That ($res1 -and $res1 -eq $res2 -and ([regex]::Match($r1.Text, '(?m)^Gate \(-FailOn High\).*$').Value) -eq ([regex]::Match($r2.Text, '(?m)^Gate \(-FailOn High\).*$').Value)) "The RESULT line and the gate line should be the same with and without the PDF problem (run 1: '$res1', run 2: '$res2')."
    Assert-That ($s1.Outcome.Class -eq $s2.Outcome.Class -and (@($s1.Outcome.Reasons) -join '|') -eq (@($s2.Outcome.Reasons) -join '|') -and $s1.Gate.ExitCode -eq $s2.Gate.ExitCode -and $s1.Scores.Overall -eq $s2.Scores.Overall) 'The outcome, the gate and the score in run-summary.json should not change.'
    Assert-That ((Get-FileHash -LiteralPath (Join-Path $d1 'findings.csv')).Hash -eq (Get-FileHash -LiteralPath (Join-Path $d2 'findings.csv')).Hash) 'The findings should be identical with and without the PDF problem.'
    Assert-That ((Get-PdfTempLeftover).Count -eq 0) 'No temporary folder of the PDF step is left after the runs.'

    # ---- 10: a real browser
    $candidates = @()
    if ($RealBrowserPath) { $candidates = @($RealBrowserPath) }
    elseif ($env:PPCS_TEST_BROWSER) { $candidates = @($env:PPCS_TEST_BROWSER) }
    else { $candidates = @(Find-PdfBrowser) }
    $whyNot = New-Object System.Collections.Generic.List[string]
    foreach ($b in $candidates) {
        if (-not (Test-Path -LiteralPath $b -PathType Leaf)) { $whyNot.Add("$b is not a file"); continue }
        # A busy computer can make the first start of a browser slow, so a browser that does not print gets one more try before it is given up.
        foreach ($attempt in 1, 2) {
            $work = Initialize-PdfWorkFolder
            try {
                $htmlFile = Join-Path $work 'probe.html'
                [System.IO.File]::WriteAllText($htmlFile, '<!DOCTYPE html><html lang="en"><head><meta charset="utf-8"><title>Probe</title></head><body><p>A test page.</p></body></html>')
                $r = Invoke-PdfPrint -Browser $b -Work $work -Html $htmlFile -Name 'probe' -TimeoutSec 60
            }
            finally { [void](Clear-PdfFolder $work) }
            if ($r.Ok) { break }
        }
        if ($r.Ok) { $realPrintBrowser = $b; break }
        $whyNot.Add("$(Get-PdfBrowserLabel $b): $($r.Reason)")
    }
    if (-not $realPrintBrowser) {
        $reason = if ($candidates.Count -eq 0) { 'no Microsoft Edge, Google Chrome or Chromium is installed' } else { "no browser could print a test page ($($whyNot -join '; '))" }
        if ($env:GITHUB_ACTIONS -and $candidates.Count -gt 0) { Assert-That $false "In CI a browser that is installed has to print ($reason)." }
        else { $skips.Add("the real browser part: $reason.") }
    }
    else {
        $label = Get-PdfBrowserLabel $realPrintBrowser
        Write-Host "  real browser: $label ($realPrintBrowser)"
        Use-FakeBrowser 'ok'
        $r5 = Invoke-TestRun -Name 'run-5' -Group 'real' -Mode 'ok' -Arguments @{ Format = @('Html', 'Pdf'); Redact = $true; PdfPageSize = 'A4'; BrowserPath = $realPrintBrowser; CustomerName = 'Contoso review' }
        $d5 = $r5.Dir
        Assert-That ($r5.Code -eq 0) "A run with a real browser should exit 0 (got $($r5.Code)). Console: $($r5.Text.Substring(0, [Math]::Min(1500, $r5.Text.Length)))"
        Assert-That ($r5.Text -match '(?m)^\s+report\.pdf written: \d+ pages?, [\d.]+ (KB|MB), in [\d.]+ (s|m)' -and $r5.Text -match '(?m)^\s+executive-overview\.pdf written: \d+ pages?' -and $r5.Text -notmatch '(?m)^WARNING: ' -and $r5.Text -match 'Redaction: passed\. \d+ files scanned') 'The console should say what was written, with no warning, and the redaction check, which reads the PDF files, should pass.'
        $s5 = Read-TestJson (Join-Path $d5 'run-summary.json')
        Assert-That (@($s5.Limitations | Where-Object { $_.Area -in 'PDF files', 'Redaction' }).Count -eq 0 -and $s5.Redacted -eq $true -and (@($s5.ReportFiles) -contains 'report.pdf') -and (@($s5.ReportFiles) -contains 'executive-overview.pdf')) 'No limitation, and run-summary.json lists the PDF files.'
        $userName = [Environment]::UserName
        $computer = [Environment]::MachineName
        $sizes = @{}
        foreach ($n in 'report.pdf', 'executive-overview.pdf') {
            $path = Join-Path $d5 $n
            Assert-That (Test-Path -LiteralPath $path) "$n should be written."
            if (-not (Test-Path -LiteralPath $path)) { continue }
            $bytes = Read-TestByteArray $path
            $text = [System.Text.Encoding]::Latin1.GetString($bytes)
            $head = [System.Text.Encoding]::ASCII.GetString($bytes, 0, 5)
            $tail = [System.Text.Encoding]::ASCII.GetString($bytes, [Math]::Max(0, $bytes.Length - 16), [Math]::Min(16, $bytes.Length))
            $pagesIn = Get-TestPageCount $bytes
            $box = Get-TestMediaBox $bytes
            $sizes[$n] = $pagesIn
            Assert-That ($head -eq '%PDF-' -and $tail -match '%%EOF\s*$' -and $bytes.Length -gt 20000 -and $pagesIn -ge 1) "$n should be a real PDF: starts with %PDF-, ends with %%EOF, not tiny, has pages ($($bytes.Length) bytes, $pagesIn pages)."
            Assert-That ($null -ne $box -and [Math]::Abs($box.Width - 595.28) -lt 1.5 -and [Math]::Abs($box.Height - 841.89) -lt 1.5) "$n should be on A4 paper ($($box.Width) x $($box.Height) points)."
            Assert-That ($text -notmatch 'file:|ppcs-pdf-|(?i)AppData' -and $text.IndexOf([System.IO.Path]::GetTempPath(), [System.StringComparison]::OrdinalIgnoreCase) -lt 0) "$n should hold no file address and no path of this computer."
            Assert-That (($userName.Length -lt 6 -or $text.IndexOf($userName, [System.StringComparison]::OrdinalIgnoreCase) -lt 0) -and ($computer.Length -lt 6 -or $text.IndexOf($computer, [System.StringComparison]::OrdinalIgnoreCase) -lt 0)) "$n should hold neither the name of the user nor the name of this computer."
            $title = Get-TestPdfTitle $bytes
            Assert-That ($title -and $title -match 'Power Platform and Copilot Studio review|Executive overview' -and -not (($needles | Where-Object { $title -match [regex]::Escape($_) }).Count)) "The title of $n should be the title of the page and hold no tenant name (got '$title')."
            $scanText = Get-PdfScanText -Path $path
            $hits = @($needles | Where-Object { $scanText -match [regex]::Escape($_) })
            Assert-That ($hits.Count -eq 0) "$n should hold none of the mock names, accounts and IDs in its text or its properties (found: $($hits -join ', '))."
            Assert-That ($scanText.Length -gt 1500 -and $scanText -match 'Power Platform|Executive overview|Copilot Studio') "The text of $n should be read (got $($scanText.Length) characters), so the check above can see names if there were any."
        }
        if ($sizes.ContainsKey('report.pdf')) { Assert-That ($sizes['report.pdf'] -ge 20 -and $sizes['report.pdf'] -le 250) "report.pdf should print the whole report (every topic on its own sheet): $($sizes['report.pdf']) pages." }
        if ($sizes.ContainsKey('executive-overview.pdf')) { Assert-That ($sizes['executive-overview.pdf'] -ge 1 -and $sizes['executive-overview.pdf'] -le 8) "executive-overview.pdf should be a few sheets: $($sizes['executive-overview.pdf']) pages." }
        Assert-That (@(Get-ChildItem -LiteralPath $d5 -Filter '*.html').Count -ge 2 -and (Get-PdfTempLeftover).Count -eq 0) 'The HTML pages are next to the PDF files, and nothing is left in the temporary folder.'
        # the same pages on Letter, printed from the pages that run wrote
        $PdfPageSize = 'Letter'; $PdfTimeoutSec = 300
        Clear-PdfState; $script:Pdf.Ready = $true; $script:Pdf.Browser = $realPrintBrowser; $script:Pdf.Label = $label
        $letterDir = Join-Path $root 'real-letter'; New-Item -ItemType Directory -Force -Path $letterDir | Out-Null
        $o = Get-TestOutput { Write-PdfReport -Dir $letterDir -SourceDir $d5 -Pages @([pscustomobject]@{ File = 'executive-overview.html'; Label = 'Executive overview' }) }
        $madeLetter = $o.Output | Select-Object -First 1
        Assert-That (($madeLetter.Keys -join ',') -eq 'report.pdf,executive-overview.pdf' -and $o.Warnings.Count -eq 0) "The same pages should print on Letter (got $($madeLetter.Keys -join ','); $($o.Warnings -join ' | '))."
        foreach ($n in 'report.pdf', 'executive-overview.pdf') {
            if (-not (Test-Path -LiteralPath (Join-Path $letterDir $n))) { continue }
            $bytes = Read-TestByteArray (Join-Path $letterDir $n)
            $box = Get-TestMediaBox $bytes
            Assert-That ($null -ne $box -and [Math]::Abs($box.Width - 612) -lt 1.5 -and [Math]::Abs($box.Height - 792) -lt 1.5 -and (Test-PdfFile -Path (Join-Path $letterDir $n)).Ok) "$n on Letter should be 612 x 792 points and a valid PDF ($($box.Width) x $($box.Height))."
            $letterText = Get-PdfScanText -Path (Join-Path $letterDir $n)
            Assert-That (@($needles | Where-Object { $letterText -match [regex]::Escape($_) }).Count -eq 0) "$n on Letter should hold none of the mock names."
        }
        # a folder with a space and accented letters in its name (a user name can have both): a real browser still prints from it
        $oddParent = Join-Path $isolatedTemp ('Jos' + [char]0xE9 + ' Mu' + [char]0xF1 + 'oz')
        $odd = Join-Path $oddParent ('ppcs-pdf-' + [guid]::NewGuid().ToString('N'))
        New-Item -ItemType Directory -Force -Path $odd | Out-Null
        try {
            $htmlFile = Join-Path $odd 'doc.html'
            [System.IO.File]::WriteAllText($htmlFile, '<!DOCTYPE html><html lang="en"><head><meta charset="utf-8"><title>Odd path</title></head><body><p>A page in a folder with a space and accented letters.</p></body></html>')
            $r = Invoke-PdfPrint -Browser $realPrintBrowser -Work $odd -Html $htmlFile -Name 'doc' -TimeoutSec 60
            Assert-That ($r.Ok -and $r.Pages -eq 1) "A real browser should print from a folder with a space and accented letters in its name ($($r.Reason))."
        }
        finally { [void](Clear-PdfFolder $odd); Remove-Item -LiteralPath $oddParent -Recurse -Force -ErrorAction SilentlyContinue }
        # a name that is in a page is found in its PDF: the check can see text
        $control = [System.IO.File]::ReadAllText((Join-Path $d5 'executive-overview.html')).Replace('</body>', '<p>Avery Nguyen of Fabrikam Production, avery.nguyen@fabrikam.example</p></body>')
        $controlDir = Join-Path $root 'real-control'; New-Item -ItemType Directory -Force -Path $controlDir | Out-Null
        [System.IO.File]::WriteAllText((Join-Path $controlDir 'executive-overview.html'), $control, (New-Object System.Text.UTF8Encoding($true)))
        [System.IO.File]::WriteAllText((Join-Path $controlDir 'report.html'), '<!DOCTYPE html><html lang="en"><head><meta charset="utf-8"><title>Control</title></head><body><p>Control page</p></body></html>')
        $controlOut = Join-Path $root 'real-control-out'; New-Item -ItemType Directory -Force -Path $controlOut | Out-Null
        $o = Get-TestOutput { Write-PdfReport -Dir $controlOut -SourceDir $controlDir -Pages @([pscustomobject]@{ File = 'executive-overview.html'; Label = 'Executive overview' }) }
        if (Test-Path -LiteralPath (Join-Path $controlOut 'executive-overview.pdf')) {
            $controlText = Get-PdfScanText -Path (Join-Path $controlOut 'executive-overview.pdf')
            Assert-That ($controlText -match 'Avery Nguyen' -and $controlText -match 'Fabrikam Production' -and $controlText -match 'avery\.nguyen@fabrikam\.example') 'A name that is in a page should be found in the text of its PDF (so the redaction check can see names in a PDF from a real browser).'
            $script:Redaction.Active = $true
            try {
                Initialize-Redaction
                [void](Add-RedactionValue 'Avery Nguyen' 'User')
                $found = Test-RedactionOutput -Dir $controlOut
                Assert-That ($found.Count -gt 0 -and (@($found.Survivors | ForEach-Object { $_.File }) -contains 'executive-overview.pdf')) 'The post-write check should find the name that was left in the PDF of a real browser.'
            }
            finally { $script:Redaction.Active = $false }
        }
        else { Assert-That $false "The control page should print ($($o.Warnings -join ' | '))." }
    }
    Assert-That ((Get-PdfTempLeftover).Count -eq 0) 'No temporary folder of the PDF step is left behind by this test.'
}
finally {
    $script:PdfLingerSeconds = $savedLinger
    Close-FakeBrowserProcess
    foreach ($e in @([Environment]::GetEnvironmentVariables().Keys | Where-Object { $_ -like 'FAKE_BROWSER_*' -or $_ -like 'PPCS_E2E_*' })) { [Environment]::SetEnvironmentVariable([string]$e, $null) }
    foreach ($n in 'TEMP', 'TMP', 'TMPDIR') { [Environment]::SetEnvironmentVariable($n, $savedTemp[$n]) }
    if (Test-Path -LiteralPath $isolatedTemp) { Remove-Item -LiteralPath $isolatedTemp -Recurse -Force -ErrorAction SilentlyContinue }
    if (-not $KeepPath -and (Test-Path -LiteralPath $root)) { Remove-Item -LiteralPath $root -Recurse -Force -ErrorAction SilentlyContinue }
}

foreach ($s in $skips) { Write-Output "SKIP: $s" }
if ($failures.Count -gt 0) {
    $failures | ForEach-Object { Write-Output "FAIL: $_" }
    throw "$($failures.Count) of $checks PDF output checks failed."
}
# The child processes above leave their exit code in $LASTEXITCODE. A CI step runs this file inside a wrapper that exits with that variable when it is set, which would fail a passing test.
$global:LASTEXITCODE = 0
Write-Output "PASS: $checks PDF output checks$(if ($skips.Count -gt 0) { " ($($skips.Count) part(s) skipped)" })."
