<#
.SYNOPSIS
    Checks that the evidence CSV export and the HTML tables take the fast path for plain cells and write exactly what they wrote before.
.DESCRIPTION
    Exporting the evidence behind every finding and drawing the report tables converted every cell through several small functions, which dominated the
    time to write a report for a large tenant (most of all on Windows PowerShell 5.1). Plain text cells now skip those functions. This test checks, without a tenant:
      1. that output is byte for byte what the original code wrote (the original functions are kept below as references) for text, formula-leading cells,
         US-format and ISO dates, account IDs, numbers, booleans, null, arrays, DateTime values, GUIDs and URIs, with and without redaction;
      2. that Save-Evidence writes the same files as before, including cells that hold a list;
      3. that plain text cells do not call the helper functions at all, while the shapes that need them (a US-format date, an account ID) still do.
    It prints the time the references and the current code take for the same rows, so a slowdown is visible; the pass or fail does not depend on timing.
    It exits with code 1 when anything is wrong. It runs in CI on both editions.
.EXAMPLE
    .\tools\Test-OutputFastPaths.ps1
#>
[CmdletBinding()]
param([string]$ScriptPath)

$ErrorActionPreference = 'Stop'
# $PSScriptRoot is not set yet while parameter defaults are evaluated on Windows PowerShell 5.1, so defaults are resolved here.
$toolsDir = if ($PSScriptRoot) { $PSScriptRoot } else { Split-Path -Parent $MyInvocation.MyCommand.Path }
if (-not $ScriptPath) { $ScriptPath = Join-Path (Split-Path -Parent $toolsDir) 'Invoke-PPCSReview.ps1' }

$env:PPCS_DOTSOURCE = '1'
. $ScriptPath 3>$null

$failures = New-Object System.Collections.Generic.List[string]
$checks = 0
function Assert-That {
    param([bool]$Condition, [string]$Message)
    $script:checks++
    if (-not $Condition) { $script:failures.Add($Message) }
}

# ---- the code as it was before the fast paths, kept as the reference
function ConvertTo-CellTextReference {
    param($Value)
    if ($null -eq $Value) { return '' }
    if ($Value -is [bool]) { return $(if ($Value) { 'Yes' } else { 'No' }) }
    if ($Value -is [datetime]) { return $Value.ToString('yyyy-MM-dd') }
    if ($Value -is [System.Collections.IEnumerable] -and $Value -isnot [string]) { return (@($Value | ForEach-Object { ConvertTo-CellTextReference $_ }) -join '; ') }
    $s = ConvertTo-IsoText ([string]$Value)
    if ($s -match '^\d{4}-\d{2}-\d{2}[T ]\d{2}:\d{2}') { return $s.Substring(0, 10) }
    return (Resolve-OwnerLabel $s)
}

function Export-SafeCsvReference {
    param($Rows, [string]$Path, [switch]$Raw)
    $redact = ($script:Redaction.Active -and -not $Raw)
    $safe = foreach ($r in @($Rows)) {
        $o = [ordered]@{}
        foreach ($p in $r.PSObject.Properties) {
            $cell = $p.Value
            if ($redact -and ($cell -is [string] -or $cell -is [guid] -or $cell -is [uri])) { $cell = Protect-Text ([string]$cell) }
            $o[$p.Name] = ConvertTo-SafeCsvCell $cell
        }
        [pscustomobject]$o
    }
    $csvParam = if ($PSVersionTable.PSVersion.Major -lt 6) { @{ NoTypeInformation = $true } } else { @{} }
    $lines = @($safe | ConvertTo-Csv @csvParam)
    [System.IO.File]::WriteAllLines($Path, $lines, (New-Object System.Text.UTF8Encoding($true)))
}

function Format-HtmlTableReference {
    param($Rows, [string[]]$Columns, [string]$Class = '', [int]$Limit = 0, [string]$BarColumn = '', [string[]]$ChipColumns = @(), [string[]]$WideColumns = @(), [string]$MoreLabel = 'rows', [string[]]$HtmlColumns = @())
    $items = @($Rows | Where-Object { $null -ne $_ })
    if ($items.Count -eq 0) { return '' }
    if (-not $Columns -or $Columns.Count -eq 0) { $Columns = @($items[0].PSObject.Properties.Name) }
    $max = 0.0
    if ($BarColumn) {
        foreach ($r in $items) { $v = 0.0; if ([double]::TryParse([string]$r.$BarColumn, [System.Globalization.NumberStyles]::Float, [System.Globalization.CultureInfo]::InvariantCulture, [ref]$v) -and $v -gt $max) { $max = $v } }
    }
    $limited = ($Limit -gt 0 -and $items.Count -gt $Limit)
    $lim = if ($limited) { " data-limit='$Limit'" } else { '' }
    $sb = New-Object System.Text.StringBuilder
    [void]$sb.Append("<div class='tablewrap'><table class='data sortable $Class'$lim><thead><tr>")
    foreach ($c in $Columns) { [void]$sb.Append("<th scope='col'>$(Format-Html $c)</th>") }
    [void]$sb.Append('</tr></thead><tbody>')
    $i = 0
    foreach ($r in $items) {
        $i++
        $x = if ($limited -and $i -gt $Limit) { " class='xrow'" } else { '' }
        [void]$sb.Append("<tr$x>")
        foreach ($c in $Columns) {
            $raw = $r.$c
            $txt = ConvertTo-CellTextReference $raw
            if ($HtmlColumns -contains $c) { [void]$sb.Append("<td>$raw</td>") }
            elseif ($BarColumn -and $c -eq $BarColumn -and $max -gt 0) {
                $v = 0.0
                [void][double]::TryParse([string]$raw, [System.Globalization.NumberStyles]::Float, [System.Globalization.CultureInfo]::InvariantCulture, [ref]$v)
                $pct = [int][math]::Round(100 * $v / $max, 0)
                if ($v -gt 0 -and $pct -lt 3) { $pct = 3 }
                [void]$sb.Append("<td class='barcell' data-v='$v'><span class='bar'><i style='width:$pct%'></i></span><b>$(Format-Html $txt)</b></td>")
            }
            elseif ($ChipColumns -contains $c -and $txt) { [void]$sb.Append("<td><span class='chip r-$(Format-Html $txt)'>$(Format-Html $txt)</span></td>") }
            elseif ($WideColumns -contains $c) { [void]$sb.Append("<td class='wide'>$(Format-Html $txt)</td>") }
            else { [void]$sb.Append("<td>$(Format-Html $txt)</td>") }
        }
        [void]$sb.Append('</tr>')
    }
    [void]$sb.Append('</tbody></table></div>')
    if ($limited) { [void]$sb.Append("<button type='button' class='more' data-more='$($items.Count)' data-label='$MoreLabel'>Show all $($items.Count) $MoreLabel</button>") }
    return $sb.ToString()
}

function Get-FirstDifference {
    param([string]$A, [string]$B)
    $x = $A -split "`r?`n"; $y = $B -split "`r?`n"
    for ($i = 0; $i -lt [Math]::Max($x.Count, $y.Count); $i++) {
        if ($x[$i] -cne $y[$i]) { return "line $($i + 1): was '$($x[$i])', now '$($y[$i])'" }
    }
    return ''
}

# ---- cells of every shape the report and the evidence files meet
$known = '3f2b6d1a-0000-4000-8000-0123456789ab'
$script:OwnerNames[$known] = 'Avery Nguyen'
$list = New-Object System.Collections.ArrayList
[void]$list.Add('x'); [void]$list.Add('y')
$cells = @(
    'Plain text', '', $null, '=SUM(A1)', '+1', '-1', '@name', "`tTabbed", "`rReturn", 'Environment 12', 'a<b>&"c"', "it's", 'x', ('x' * 36), ('y' * 19),
    '2026-01-02T03:04:05Z', '2026-01-02 03:04', '2026-01-02T03', '2026-13-45T99:99', '0001-01-01', '01/02/2026 03:04:05', ('01/02/2026 03:04:05' + "`n"), '1/2/2026 3:04:05', '12/31/2026 23:59:59',
    $known, $known.ToUpper(), '11111111-2222-3333-4444-555555555555', [guid]$known, [uri]'https://contoso.example/a/b?x=1',
    7, -7, 7.5, [int64]5000000000, $true, $false, [datetime]'2026-03-04T05:06:07', [datetime]::SpecifyKind([datetime]'2026-03-04T05:06:07', [DateTimeKind]::Utc),
    @('a', 'b', $null, 5), $list, [pscustomobject]@{ A = 1 }
)
$rows = New-Object System.Collections.ArrayList
$n = 0
foreach ($c in $cells) { $n++; [void]$rows.Add([pscustomobject]@{ Index = $n; Name = "Item $n"; Cell = $c; Owner = $known; Environment = 'Contoso Prod' }) }
$rows = $rows.ToArray()

$work = Join-Path ([IO.Path]::GetTempPath()) ('ppcs-fastpath-' + [guid]::NewGuid().ToString('N'))
New-Item -ItemType Directory -Force $work | Out-Null
try {
    # ---- 1. ConvertTo-CellText
    foreach ($c in $cells) {
        $a = ConvertTo-CellTextReference $c
        $b = ConvertTo-CellText $c
        Assert-That ($a -ceq $b) "ConvertTo-CellText differs for '$c' ($(if ($null -ne $c) { $c.GetType().Name } else { 'null' })): was '$a', now '$b'."
    }
    Assert-That ((ConvertTo-CellText $known) -ceq 'Avery Nguyen') 'An account ID that is known should still show the friendly name.'
    Assert-That ((ConvertTo-CellText '01/02/2026 03:04:05') -ceq '2026-01-02') 'A US-format date time should still read as an ISO date.'

    # ---- 2. Export-SafeCsv, plain and with redaction on
    foreach ($redact in $false, $true) {
        $script:Redaction.Active = $redact
        if ($redact) { function Protect-Text { param([string]$Text) 'R<' + $Text + '>' } }
        $ref = Join-Path $work "ref-$redact.csv"; $new = Join-Path $work "new-$redact.csv"
        Export-SafeCsvReference -Rows $rows -Path $ref
        Export-SafeCsv -Rows $rows -Path $new
        $refText = [IO.File]::ReadAllText($ref); $newText = [IO.File]::ReadAllText($new)
        Assert-That ($refText -ceq $newText) "Export-SafeCsv must write the same file as before (redaction $redact): $(Get-FirstDifference $refText $newText)"
        if (-not $redact) {
            Assert-That ($newText -match "'=SUM\(A1\)" -and $newText -match "'@name" -and $newText -match "'-1" -and $newText -match "'\+1") 'Cells that start a formula should still be neutralized.'
            Assert-That ($newText -match '2026-01-02 03:04:05') 'A US-format date time should still be written as ISO text.'
        }
    }
    $script:Redaction.Active = $false
    Remove-Item Function:\Protect-Text -ErrorAction SilentlyContinue
    . $ScriptPath 3>$null

    # ---- 3. Save-Evidence writes the same evidence files as the two-step code did, including a cell that holds a list
    $script:Findings.Clear()
    $evidence = @(
        [pscustomobject]@{ Environment = 'Contoso Prod'; Agent = 'HR bot'; Channels = @('Teams', 'Web'); Note = '=cmd'; Count = 3; Modified = '01/02/2026 03:04:05' }
        [pscustomobject]@{ Environment = 'Contoso Dev'; Agent = 'IT bot'; Channels = @(); Note = ''; Count = 0; Modified = '2026-01-02T03:04:05Z' }
    )
    Add-Finding -Id '9.4' -Title 'Evidence with a list cell' -Status Warning -Evidence $evidence
    Add-Finding -Id '9.5' -Title 'Evidence of plain rows' -Status Info -Evidence @($rows | Select-Object -First 6)
    $evDir = Join-Path $work 'evidence'
    New-Item -ItemType Directory -Force $evDir | Out-Null
    Save-Evidence $evDir
    foreach ($f in $script:Findings) {
        $slug = ((Protect-Text $f.Title) -replace '[^A-Za-z0-9]+', '-').Trim('-')
        $name = "$($f.Key)-$($f.Id)-$slug.csv"
        $flat = $f.Evidence | ForEach-Object {
            $o = [ordered]@{}
            foreach ($p in $_.PSObject.Properties) { $o[$p.Name] = if ($p.Value -is [System.Collections.IEnumerable] -and $p.Value -isnot [string]) { (@($p.Value) -join '; ') } else { $p.Value } }
            [pscustomobject]$o
        }
        $refFile = Join-Path $work "ref-$name"
        Export-SafeCsvReference -Rows @($flat) -Path $refFile
        Assert-That ((Test-Path (Join-Path $evDir $name)) -and ([IO.File]::ReadAllText($refFile) -ceq [IO.File]::ReadAllText((Join-Path $evDir $name)))) "Save-Evidence must write the same evidence file as before ($name)."
        Assert-That ($f.EvidenceFile -ceq "evidence/$name") "Save-Evidence should record the evidence file name for $name."
    }
    Assert-That ([IO.File]::ReadAllText((Join-Path $evDir (Get-ChildItem $evDir -Filter 'F001-*').Name)) -match 'Teams; Web') 'A cell that holds a list should be written as its items joined with semicolons.'

    # ---- 4. Format-HtmlTable
    $configs = @(
        @{ Name = 'default columns'; Args = @{} }
        @{ Name = 'columns and limit'; Args = @{ Columns = @('Index', 'Name', 'Cell', 'Owner'); Limit = 5; MoreLabel = 'cells' } }
        @{ Name = 'bar, chip, wide'; Args = @{ Columns = @('Name', 'Index', 'Environment', 'Cell'); BarColumn = 'Index'; ChipColumns = @('Environment'); WideColumns = @('Cell') } }
        @{ Name = 'html column'; Args = @{ Columns = @('Name', 'Cell'); HtmlColumns = @('Name'); Class = 'narrow' } }
        @{ Name = 'a column that is chip and wide'; Args = @{ Columns = @('Cell', 'Name'); ChipColumns = @('Cell'); WideColumns = @('Cell') } }
        @{ Name = 'bar column of zeros'; Args = @{ Columns = @('Name', 'Cell'); BarColumn = 'Cell' } }
        @{ Name = 'column names in another case'; Args = @{ Columns = @('name', 'CELL'); ChipColumns = @('cell'); HtmlColumns = @('NAME') } }
    )
    foreach ($cfg in $configs) {
        $a = Format-HtmlTableReference -Rows $rows @($cfg.Args)
        $b = Format-HtmlTable -Rows $rows @($cfg.Args)
        Assert-That ($a -ceq $b) "Format-HtmlTable must write the same HTML as before ($($cfg.Name))."
    }
    Assert-That ((Format-HtmlTable -Rows @() -Columns @('A')) -eq '') 'No rows should still give no table.'
    Assert-That ((Format-HtmlTable -Rows @($null) -Columns @('A')) -eq '') 'Only null rows should still give no table.'
    $hostile = @([pscustomobject]@{ Name = '<script>alert(1)</script>'; Cell = '"><img src=x onerror=alert(1)>' })
    $hostileHtml = Format-HtmlTable -Rows $hostile -Columns @('Name', 'Cell') -ChipColumns @('Cell')
    Assert-That ($hostileHtml -notmatch '<script>|<img' -and $hostileHtml -match '&lt;script&gt;') 'Hostile text must stay encoded in the table.'

    # ---- 5. plain cells do not call the helper functions; the shapes that need them still do
    $script:Calls = @{ 'ConvertTo-IsoText' = 0; 'Resolve-OwnerLabel' = 0; 'ConvertTo-SafeCsvCell' = 0; 'Format-Html' = 0 }
    $inner = @{}
    foreach ($name in $script:Calls.Keys) { $inner[$name] = (Get-Command $name -CommandType Function).ScriptBlock }
    function ConvertTo-IsoText { param([string]$Text) $script:Calls['ConvertTo-IsoText']++; & $inner['ConvertTo-IsoText'] $Text }
    function Resolve-OwnerLabel { param($Id) $script:Calls['Resolve-OwnerLabel']++; & $inner['Resolve-OwnerLabel'] $Id }
    function ConvertTo-SafeCsvCell { param($Value) $script:Calls['ConvertTo-SafeCsvCell']++; & $inner['ConvertTo-SafeCsvCell'] $Value }
    function Format-Html { param($s) $script:Calls['Format-Html']++; & $inner['Format-Html'] $s }
    function Reset-Calls { foreach ($k in @($script:Calls.Keys)) { $script:Calls[$k] = 0 } }

    $plain = @(1..40 | ForEach-Object { [pscustomobject]@{ Name = "Item $_"; Environment = "Environment $_"; Note = 'default environment; no data policy'; Url = 'https://contoso.example/a'; Count = $_; Managed = ($_ % 2 -eq 0) } })
    Reset-Calls
    $null = Format-HtmlTable -Rows $plain -Columns @('Name', 'Environment', 'Note', 'Url', 'Count', 'Managed')
    Assert-That ($script:Calls['ConvertTo-IsoText'] -eq 0 -and $script:Calls['Resolve-OwnerLabel'] -eq 0) "A table of plain text cells should not call ConvertTo-IsoText or Resolve-OwnerLabel (called $($script:Calls['ConvertTo-IsoText']) and $($script:Calls['Resolve-OwnerLabel']) times)."
    Assert-That ($script:Calls['Format-Html'] -le 6) "A table should encode its cells directly; only the 6 column headings may call Format-Html (called $($script:Calls['Format-Html']) times)."
    Reset-Calls
    $null = ConvertTo-CellText 'Plain text'
    Assert-That ($script:Calls['ConvertTo-IsoText'] -eq 0 -and $script:Calls['Resolve-OwnerLabel'] -eq 0) 'A plain string should be returned without the date and owner helpers.'
    Reset-Calls
    $null = ConvertTo-CellText '01/02/2026 03:04:05'
    Assert-That ($script:Calls['ConvertTo-IsoText'] -eq 1) 'A US-format date time should still go through ConvertTo-IsoText.'
    Reset-Calls
    $null = ConvertTo-CellText $known
    Assert-That ($script:Calls['Resolve-OwnerLabel'] -eq 1) 'An account ID should still go through Resolve-OwnerLabel.'

    Reset-Calls
    $null = Export-SafeCsv -Rows $plain -Path (Join-Path $work 'plain.csv')
    Assert-That ($script:Calls['ConvertTo-SafeCsvCell'] -eq 0 -and $script:Calls['ConvertTo-IsoText'] -eq 0) "Exporting plain text cells should not call ConvertTo-SafeCsvCell or ConvertTo-IsoText (called $($script:Calls['ConvertTo-SafeCsvCell']) and $($script:Calls['ConvertTo-IsoText']) times)."
    Reset-Calls
    Export-SafeCsv -Rows @([pscustomobject]@{ A = '01/02/2026 03:04:05'; B = [datetime]'2026-03-04T05:06:07' }) -Path (Join-Path $work 'dates.csv')
    Assert-That ($script:Calls['ConvertTo-IsoText'] -ge 1 -and $script:Calls['ConvertTo-SafeCsvCell'] -ge 1) 'Dates should still be converted by ConvertTo-IsoText and ConvertTo-SafeCsvCell.'

    # ---- the time the references and the current code take for the same rows (information only)
    foreach ($name in 'ConvertTo-IsoText', 'Resolve-OwnerLabel', 'ConvertTo-SafeCsvCell', 'Format-Html') { Set-Item -Path "Function:\$name" -Value $inner[$name] }
    $big = @(1..300 | ForEach-Object { [pscustomobject]@{ Name = "Item $_"; Environment = "Environment $_"; Owner = $known; Modified = '2026-01-02T03:04:05Z'; Count = $_; Managed = ($_ % 2 -eq 0); Note = 'default environment; no data policy'; Url = 'https://contoso.example/a/b' } })
    $csvRef = (Measure-Command { Export-SafeCsvReference -Rows $big -Path (Join-Path $work 'big-ref.csv') }).TotalMilliseconds
    $csvNew = (Measure-Command { Export-SafeCsv -Rows $big -Path (Join-Path $work 'big-new.csv') }).TotalMilliseconds
    $tblRef = (Measure-Command { $null = Format-HtmlTableReference -Rows $big }).TotalMilliseconds
    $tblNew = (Measure-Command { $null = Format-HtmlTable -Rows $big }).TotalMilliseconds
    Assert-That ([IO.File]::ReadAllText((Join-Path $work 'big-ref.csv')) -ceq [IO.File]::ReadAllText((Join-Path $work 'big-new.csv'))) 'The 300-row export must match the reference.'
    Write-Output ('300 rows x 8 columns on {0} {1}: CSV export {2:N0} ms before, {3:N0} ms now; HTML table {4:N0} ms before, {5:N0} ms now.' -f $PSVersionTable.PSEdition, $PSVersionTable.PSVersion, $csvRef, $csvNew, $tblRef, $tblNew)
}
finally { Remove-Item -Recurse -Force $work -ErrorAction SilentlyContinue }

if ($failures.Count -gt 0) {
    $failures | ForEach-Object { Write-Output "FAIL: $_" }
    throw "$($failures.Count) of $checks output fast path checks failed."
}
Write-Output "PASS: $checks output fast path checks."
