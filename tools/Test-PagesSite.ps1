<#
.SYNOPSIS
    Checks the GitHub Pages walkthrough (docs\index.html) and the README links it depends on: no broken links or images, a strict Content-Security-Policy, nothing loaded from outside, and no sign-in code in the README.
.DESCRIPTION
    Needs no tenant, no network and no browser. It reads docs\index.html, docs\assets, docs\.nojekyll, the self-contained HTML files of docs\sample-report and README.md, and fails when:
      1. a file the site needs is missing (index.html, .nojekyll, assets\site.css, assets\site.js);
      2. index.html has no Content-Security-Policy meta tag, or it allows more than the site needs ('unsafe-inline', 'unsafe-eval', a remote host, or a default other than 'none');
      3. index.html has an inline script, a style element or attribute, or an event handler attribute, which that policy would block;
      4. a relative link, image or script of index.html names a file that does not exist, or a link to a heading names an id that does not exist, or an id is used twice;
      5. a link that leaves the site goes anywhere but github.com/russrimm/PowerPlatformGOVerview or learn.microsoft.com, or lacks rel="noopener noreferrer";
      6. an image has no alt text, has no width and height, has dimensions that differ from the file, or the page has not exactly one h1;
      7. a picture in docs\assets\screens is not used by index.html or README.md (an orphan adds weight to the repository for nothing);
      8. a relative link or image of README.md names a file that does not exist;
      9. README.md or index.html holds a device sign-in address or an example code (the script prints them at run time);
     10. a self-contained HTML file of docs\sample-report has lost its Content-Security-Policy, so it is no longer safe to serve from Pages.
    It exits with code 1 when anything is wrong. It needs PowerShell 7 and runs in CI on PowerShell 7.
.PARAMETER RepoPath
    The repository to check. Default: the folder above this one.
.EXAMPLE
    .\tools\Test-PagesSite.ps1
#>
#requires -Version 7.0
[CmdletBinding()]
param([string]$RepoPath)

$ErrorActionPreference = 'Stop'
# $PSScriptRoot is not set yet while parameter defaults are evaluated on Windows PowerShell 5.1, so defaults are resolved here.
$toolsDir = if ($PSScriptRoot) { $PSScriptRoot } else { Split-Path -Parent $MyInvocation.MyCommand.Path }
if (-not $RepoPath) { $RepoPath = Split-Path -Parent $toolsDir }
$docs = Join-Path $RepoPath 'docs'

$failures = New-Object System.Collections.Generic.List[string]
$checks = 0
function Assert-That {
    param([bool]$Condition, [string]$Message)
    $script:checks++
    if (-not $Condition) { $script:failures.Add($Message) }
}

# ---- 1. the files the site needs
$index = Join-Path $docs 'index.html'
foreach ($rel in 'index.html', '.nojekyll', 'assets\site.css', 'assets\site.js') {
    Assert-That (Test-Path -LiteralPath (Join-Path $docs $rel) -PathType Leaf) "docs\$rel is missing."
}
if (-not (Test-Path -LiteralPath $index)) {
    $failures | ForEach-Object { Write-Output "FAIL: $_" }
    throw "docs\index.html is missing ($($failures.Count) of $checks checks failed)."
}
$html = [IO.File]::ReadAllText($index, [Text.Encoding]::UTF8)

# ---- 2. the Content-Security-Policy
$csp = [regex]::Match($html, '(?is)<meta\s+http-equiv="Content-Security-Policy"\s+content="([^"]*)"')
Assert-That $csp.Success 'index.html has no Content-Security-Policy meta tag.'
if ($csp.Success) {
    $policy = $csp.Groups[1].Value
    Assert-That ($policy -match "default-src 'none'") "The policy of index.html must start from default-src 'none'."
    Assert-That ($policy -notmatch "unsafe-(inline|eval)") "The policy of index.html allows unsafe-inline or unsafe-eval."
    Assert-That ($policy -notmatch '(?i)https?:|\*') 'The policy of index.html names a remote host or a wildcard.'
    Assert-That ($policy -match "img-src 'self' data:") "The policy of index.html must allow images from 'self' and data: only."
    Assert-That ($policy -match "style-src 'self'(;|$)") "The policy of index.html must allow styles from 'self' only."
}

# ---- 3. what that policy would block
Assert-That ([regex]::Matches($html, '(?is)<script\b(?![^>]*\bsrc=)').Count -eq 0) 'index.html has an inline script; the policy blocks it. Put it in assets\site.js.'
Assert-That ([regex]::Matches($html, '(?is)<style\b').Count -eq 0) 'index.html has a style element; the policy blocks it. Put it in assets\site.css.'
Assert-That ([regex]::Matches($html, '(?is)<[a-z][^>]*\sstyle\s*=').Count -eq 0) 'index.html has a style attribute; the policy blocks it.'
Assert-That ([regex]::Matches($html, '(?is)<[a-z][^>]*\son[a-z]+\s*=').Count -eq 0) 'index.html has an event handler attribute; the policy blocks it.'

# ---- 4 and 5. links, images and scripts
$ids = @{}
foreach ($m in [regex]::Matches($html, '(?is)\sid="([^"]+)"')) {
    $id = $m.Groups[1].Value
    Assert-That (-not $ids.ContainsKey($id)) "The id '$id' is used twice in index.html."
    $ids[$id] = $true
}
$githubRoot = 'https://github.com/russrimm/PowerPlatformGOVerview'
$references = New-Object System.Collections.Generic.List[object]
foreach ($m in [regex]::Matches($html, '(?is)<(a|img|script|link)\b([^>]*)>')) {
    $tag = $m.Groups[1].Value.ToLowerInvariant()
    $attrs = $m.Groups[2].Value
    $ref = if ($tag -in 'a', 'link') { [regex]::Match($attrs, '\shref="([^"]*)"') } else { [regex]::Match($attrs, '\ssrc="([^"]*)"') }
    if ($ref.Success) { $references.Add([pscustomobject]@{ Tag = $tag; Target = $ref.Groups[1].Value; Attrs = $attrs }) }
}
Assert-That ($references.Count -gt 50) "index.html has only $($references.Count) links and images, which is not plausible."
foreach ($r in $references) {
    $t = $r.Target
    if ($t -like 'data:*' -or $t -like 'mailto:*') { continue }
    if ($t -like 'https://*' -or $t -like 'http://*') {
        $allowed = ($t -ceq $githubRoot) -or $t.StartsWith($githubRoot + '/', [StringComparison]::Ordinal) -or $t.StartsWith('https://learn.microsoft.com/', [StringComparison]::Ordinal)
        Assert-That $allowed "index.html links to $t, which is neither this repository nor learn.microsoft.com."
        Assert-That ($r.Tag -ne 'img' -and $r.Tag -ne 'script' -and $r.Tag -ne 'link') "index.html loads $t from outside the site."
        if ($r.Tag -eq 'a') { Assert-That ($r.Attrs -match 'rel="[^"]*noopener[^"]*noreferrer[^"]*"') "The external link $t needs rel=""noopener noreferrer""." }
        continue
    }
    if ($t.StartsWith('#')) {
        if ($t.Length -gt 1) { Assert-That $ids.ContainsKey($t.Substring(1)) "index.html links to $t, but no element has that id." }
        continue
    }
    $path = ($t -split '[#?]')[0]
    Assert-That (Test-Path -LiteralPath (Join-Path $docs ($path -replace '/', '\')) -PathType Leaf) "index.html names '$path', which does not exist under docs\."
}

# ---- 6. images and headings
$images = @([regex]::Matches($html, '(?is)<img\b([^>]*)>'))
Assert-That ($images.Count -gt 40) "index.html has $($images.Count) images, which is not plausible."
$used = @{}
foreach ($m in $images) {
    $a = $m.Groups[1].Value
    $src = [regex]::Match($a, '\ssrc="([^"]*)"').Groups[1].Value
    $alt = [regex]::Match($a, '\salt="([^"]*)"')
    $w = [regex]::Match($a, '\swidth="(\d+)"')
    $h = [regex]::Match($a, '\sheight="(\d+)"')
    Assert-That ($alt.Success -and $alt.Groups[1].Value.Trim().Length -ge 20) "The image $src needs alt text that describes it."
    Assert-That ($w.Success -and $h.Success) "The image $src needs width and height, so the page does not shift while it loads."
    $file = Join-Path $docs ($src -replace '/', '\')
    if (Test-Path -LiteralPath $file) {
        $used[(Resolve-Path -LiteralPath $file).Path] = $true
        $bytes = [IO.File]::ReadAllBytes($file)
        if ($bytes.Length -ge 24 -and $bytes[1] -eq 0x50) {
            $fw = ([int]$bytes[16] -shl 24) + ([int]$bytes[17] -shl 16) + ([int]$bytes[18] -shl 8) + [int]$bytes[19]
            $fh = ([int]$bytes[20] -shl 24) + ([int]$bytes[21] -shl 16) + ([int]$bytes[22] -shl 8) + [int]$bytes[23]
            if ($w.Success -and $h.Success) { Assert-That ([int]$w.Groups[1].Value -eq $fw -and [int]$h.Groups[1].Value -eq $fh) "The image $src is ${fw}x${fh}, but index.html says $($w.Groups[1].Value)x$($h.Groups[1].Value)." }
        }
    }
}
Assert-That ([regex]::Matches($html, '(?is)<h1\b').Count -eq 1) 'index.html must have exactly one h1.'

# ---- 7. every picture of docs\assets\screens is used
$readmeText = [IO.File]::ReadAllText((Join-Path $RepoPath 'README.md'), [Text.Encoding]::UTF8)
foreach ($m in [regex]::Matches($readmeText, '\]\((docs/assets/screens/[^)\s#]+)\)')) {
    $f = Join-Path $RepoPath ($m.Groups[1].Value -replace '/', '\')
    if (Test-Path -LiteralPath $f) { $used[(Resolve-Path -LiteralPath $f).Path] = $true }
}
foreach ($f in Get-ChildItem -LiteralPath (Join-Path $docs 'assets\screens') -File -ErrorAction SilentlyContinue) {
    Assert-That $used.ContainsKey($f.FullName) "docs\assets\screens\$($f.Name) is not used by index.html or README.md."
}

# ---- 8. the relative links and images of the README
$readmeDir = $RepoPath
$inFence = $false
foreach ($line in ($readmeText -split "`r?`n")) {
    if ($line -match '^```') { $inFence = -not $inFence; continue }
    if ($inFence) { continue }
    foreach ($m in [regex]::Matches($line, '\]\(([^)\s]+)\)')) {
        $t = $m.Groups[1].Value
        if ($t -match '^(https?:|mailto:|#)') { continue }
        $path = ($t -split '[#?]')[0]
        if (-not $path) { continue }
        Assert-That (Test-Path -LiteralPath (Join-Path $readmeDir ($path -replace '/', '\'))) "README.md links to '$path', which does not exist."
    }
}

# ---- 9. no sign-in address or example code
foreach ($doc in @(@{ Name = 'README.md'; Text = $readmeText }, @{ Name = 'docs\index.html'; Text = $html })) {
    Assert-That ($doc.Text -notmatch '(?i)devicelogin|login\.microsoft\.com/device|microsoft\.com/link') "$($doc.Name) holds a device sign-in address; the script prints it at run time, so describe the step instead."
    Assert-That ($doc.Text -notmatch '(?m)^\s*\d\.\s+Enter\s+[A-Z0-9]{8,10}\s*$') "$($doc.Name) holds an example sign-in code."
    Assert-That ($doc.Text -notmatch 'H7QK9XZ2F') "$($doc.Name) holds an example sign-in code."
}

# ---- 10. the interactive sample keeps its policy when it is served from Pages
foreach ($f in Get-ChildItem -LiteralPath (Join-Path $docs 'sample-report') -Filter '*.html' -File) {
    $text = [IO.File]::ReadAllText($f.FullName, [Text.Encoding]::UTF8)
    Assert-That ($text -match '(?is)<meta\s+http-equiv="Content-Security-Policy"\s+content="[^"]*default-src ''none''[^"]*"') "docs\sample-report\$($f.Name) has no Content-Security-Policy with default-src 'none'."
}

"Checked $checks statements: $($references.Count) links and images, $($images.Count) pictures."
if ($failures.Count) {
    $failures | ForEach-Object { Write-Output "FAIL: $_" }
    throw "$($failures.Count) of $checks Pages site checks failed."
}
'The Pages site is consistent.'
