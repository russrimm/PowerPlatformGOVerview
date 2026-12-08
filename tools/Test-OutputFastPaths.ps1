<#
.SYNOPSIS
    Checks that the evidence CSV export and the HTML tables take the fast path for plain cells and write exactly what they wrote before.
.DESCRIPTION
    Exporting the evidence behind every finding and drawing the report tables converted every cell through several small functions, which dominated the
    time to write a report for a large tenant (most of all on Windows PowerShell 5.1). Plain text cells now skip those functions. This test checks, without a tenant:
      1. that output is byte for byte what the original code wrote (the original functions are kept below as references) for text, formula-leading cells,
         US-format and ISO dates, account IDs, numbers, booleans, null, arrays, DateTime values, GUIDs and URIs, with and without redaction;
      2. that Save-Evidence writes the same files as before, including cells that hold a list;
      3. that plain text cells do not call the helper functions at all, while the shapes that need them (a US-format date, an account ID) still do;
      4. that Add-EvidenceOwner and Resolve-EvidenceOwnerName give exactly what the code that called a function for every row gave (kept below as references) for
         every table shape, including hashtable, string and object rows, owners that differ only by case, empty and missing owners, a name two resources share, and
         the accounts looked up in Microsoft Graph in the same order, and that they read a table without a function call per row.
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

    # ---- 6. Add-EvidenceOwner and Resolve-EvidenceOwnerName read each table in one pass and give what the code that called a function for every row gave
    function Add-EvidenceOwnerReference {
        $plan = @{}
        foreach ($f in @($script:Findings)) {
            if ($f.EvidenceCount -le 0) { continue }
            $k = Get-EvidenceOwnerKind (@($f.Evidence)[0])
            if ($k) { $plan[[string]$f.Key] = $k }
        }
        if ($plan.Count -eq 0) { return }
        $index = Get-EvidenceOwnerIndex -Kind @($plan.Values | Select-Object -Unique)
        foreach ($f in @($script:Findings)) {
            $kind = $plan[[string]$f.Key]
            if (-not $kind) { continue }
            $rows = @($f.Evidence)
            $ids = @($rows | ForEach-Object { Get-EvidenceRowOwnerId -Row $_ -Kind $kind -Index $index })
            $labels = @($ids | ForEach-Object { Resolve-OwnerLabel $_ })
            $named = @(for ($i = 0; $i -lt $ids.Count; $i++) { if ($ids[$i] -match $script:GuidRegex -and $labels[$i] -ne $ids[$i]) { $i } }).Count -gt 0
            $worthIt = if ($kind -eq 'Owner' -or $kind -eq 'Creator') { $named } else { @($ids | Where-Object { $_ }).Count -gt 0 }
            if (-not $worthIt) { continue }
            $out = New-Object System.Collections.ArrayList
            for ($i = 0; $i -lt $rows.Count; $i++) {
                if ($null -eq $rows[$i] -or $rows[$i] -is [string] -or $rows[$i] -is [ValueType]) { [void]$out.Add($rows[$i]); continue }
                $o = [ordered]@{}
                foreach ($p in $rows[$i].PSObject.Properties) { $o[$p.Name] = $p.Value }
                $accountId = if ($ids[$i] -match $script:GuidRegex) { $ids[$i] } else { '' }
                if ($kind -eq 'Creator') { $o['CreatedBy'] = $labels[$i] }
                else {
                    $o['Owner'] = $labels[$i]
                    if ($named) { $o['OwnerId'] = $accountId }
                }
                [void]$out.Add([pscustomobject]$o)
            }
            $f.Evidence = @($out)
        }
    }
    function Get-EvidenceLookupIdReference {
        $ids = New-Object System.Collections.ArrayList
        foreach ($f in @($script:Findings)) {
            if ($f.EvidenceCount -le 0) { continue }
            $kind = Get-EvidenceOwnerKind (@($f.Evidence)[0])
            if ($kind -ne 'Owner' -and $kind -ne 'Creator') { continue }
            foreach ($row in @($f.Evidence)) {
                $id = (Get-EvidenceRowOwnerId -Row $row -Kind $kind -Index @{}).ToLower()
                if ($id -match $script:GuidRegex -and -not $script:OwnerNames.ContainsKey($id) -and -not $ids.Contains($id)) { [void]$ids.Add($id) }
            }
        }
        return @($ids)
    }
    function Get-EvidenceDump {
        $sb = New-Object System.Text.StringBuilder
        foreach ($f in @($script:Findings)) {
            [void]$sb.AppendLine("[$($f.Key)] $($f.Title) count=$($f.EvidenceCount)")
            foreach ($row in @($f.Evidence)) {
                if ($null -eq $row) { [void]$sb.AppendLine('  <null>'); continue }
                if ($row -is [string] -or $row -is [ValueType]) { [void]$sb.AppendLine("  <$($row.GetType().Name)> $row"); continue }
                if ($row -is [System.Collections.IDictionary]) { [void]$sb.AppendLine('  <dictionary> ' + ((@($row.Keys | Sort-Object | ForEach-Object { "$_=$($row[$_])" })) -join '|')); continue }
                [void]$sb.AppendLine("  <$($row.GetType().Name)> " + ((@($row.PSObject.Properties | ForEach-Object { "$($_.Name)=$($_.Value)" })) -join '|'))
            }
        }
        return $sb.ToString()
    }
    if (-not ('OwnedRowObject' -as [type])) { Add-Type -TypeDefinition 'public class OwnedRowObject { public string Agent; public string Environment; public string Owner; }' }

    $jane = '11111111-1111-1111-1111-111111111111'; $bob = '22222222-2222-2222-2222-222222222222'; $gone = '33333333-3333-3333-3333-333333333333'; $maker = '55555555-5555-5555-5555-555555555555'
    function Initialize-OwnerCorpus {
        $script:Findings.Clear(); $script:OwnerNames.Clear(); $script:OwnerUpns.Clear()
        $script:OwnerNames[$jane] = 'Jane Doe'; $script:OwnerNames[$bob] = 'bob@contoso.com'
        $script:EnvMap = @{ 'e1' = [pscustomobject]@{ Id = 'e1'; Name = 'Contoso Prod'; Type = 'Production'; CreatedById = $jane; Url = ''; DataverseId = ''; SecurityGroupId = ''; GroupId = ''; Group = '' } }
        $script:AgentView = @(
            [pscustomobject]@{ Agent = 'HR Bot'; Environment = 'Contoso Prod'; Owner = $jane }, [pscustomobject]@{ Agent = 'Twin'; Environment = 'Contoso Prod'; Owner = $jane },
            [pscustomobject]@{ Agent = 'Twin'; Environment = 'Contoso Prod'; Owner = $bob }, [pscustomobject]@{ Agent = 'Solo'; Environment = 'Contoso Dev'; Owner = $gone }
        )
        $script:Inventory = @{
            Flows = [pscustomobject]@{ Ok = $true; Data = @([pscustomobject]@{ name = 'f1'; properties = [pscustomobject]@{ displayName = 'Approvals'; environmentId = 'e1'; ownerId = $bob } }) }
            Apps = [pscustomobject]@{ Ok = $true; Data = @([pscustomobject]@{ name = 'p1'; properties = [pscustomobject]@{ displayName = 'Expenses'; environmentId = 'e1'; ownerId = $jane } }) }
        }
        # An Owner column of account IDs, in every shape an account can arrive in (known, unknown, upper case, a name that differs only by case, empty, missing, a number).
        Add-Finding -Id '7.4' -Title 'Apps with owners' -Status Warning -Evidence @(
            [pscustomobject]@{ App = 'A1'; Environment = 'Contoso Prod'; Owner = $jane; Type = 'canvas' }
            [pscustomobject]@{ App = 'A2'; Environment = 'Contoso Prod'; Owner = $jane.ToUpper(); Type = 'canvas' }
            [pscustomobject]@{ App = 'A3'; Environment = 'Contoso Prod'; Owner = $gone; Type = 'canvas' }
            [pscustomobject]@{ App = 'A4'; Environment = 'Contoso Prod'; Owner = 'Alice@contoso.com'; Type = 'canvas' }
            [pscustomobject]@{ App = 'A5'; Environment = 'Contoso Prod'; Owner = 'alice@contoso.com'; Type = 'canvas' }
            [pscustomobject]@{ App = 'A6'; Environment = 'Contoso Prod'; Owner = ''; Type = 'canvas' }
            [pscustomobject]@{ App = 'A7'; Environment = 'Contoso Prod'; Type = 'canvas' }
            [pscustomobject]@{ App = 'A8'; Environment = 'Contoso Prod'; Owner = $null; Type = 'canvas' }
            [pscustomobject]@{ App = 'A9'; Environment = 'Contoso Prod'; Owner = 5; Type = 'canvas' }
            @{ App = 'A10'; Environment = 'Contoso Prod'; Owner = $bob }
            'a plain string row'
            [pscustomobject]@{ App = 'A11'; Environment = 'Contoso Prod'; Owner = $bob; Type = 'model' })
        # An Owner column where nobody can be named: left exactly as it was.
        Add-Finding -Id '7.4' -Title 'Apps nobody can name' -Status Warning -Evidence @([pscustomobject]@{ App = 'B1'; Environment = 'Contoso Prod'; Owner = $gone }, [pscustomobject]@{ App = 'B2'; Environment = 'Contoso Prod'; Owner = 'plain@contoso.com' })
        # Agents, flows and apps named with their environment: the owner comes from the inventory (a name two owners share has none; the match ignores case).
        Add-Finding -Id '9.4' -Title 'Agents with owners' -Status Warning -Evidence @(
            [pscustomobject]@{ Agent = 'HR Bot'; Environment = 'Contoso Prod'; Auth = 'None' }
            [pscustomobject]@{ Agent = 'hr bot'; Environment = 'CONTOSO PROD'; Auth = 'None' }
            [pscustomobject]@{ Agent = 'Twin'; Environment = 'Contoso Prod'; Auth = 'None' }
            [pscustomobject]@{ Agent = 'Solo'; Environment = 'Contoso Dev'; Auth = 'None' }
            [pscustomobject]@{ Agent = 'Unknown'; Environment = 'Contoso Prod'; Auth = 'None' }
            [pscustomobject]@{ Agent = $null; Environment = 'Contoso Prod'; Auth = 'None' }
            [pscustomobject]@{ Agent = 'HR Bot'; Auth = 'None' }
            @{ Agent = 'HR Bot'; Environment = 'Contoso Prod' }
            [OwnedRowObject]@{ Agent = 'HR Bot'; Environment = 'Contoso Prod'; Owner = 'x' })
        Add-Finding -Id '9.4' -Title 'Agents nobody owns' -Status Warning -Evidence @([pscustomobject]@{ Agent = 'Ghost'; Environment = 'Contoso Prod' })
        Add-Finding -Id '8.2' -Title 'Flows with owners' -Status Warning -Evidence @([pscustomobject]@{ Flow = 'Approvals'; Environment = 'Contoso Prod'; State = 'On' }, [pscustomobject]@{ Flow = 'Other'; Environment = 'Contoso Prod'; State = 'On' })
        Add-Finding -Id '7.4' -Title 'Apps from the inventory' -Status Warning -Evidence @([pscustomobject]@{ App = 'Expenses'; Environment = 'Contoso Prod' }, [pscustomobject]@{ App = 'Nothing'; Environment = 'Contoso Prod' })
        # Environments name their creator; tables that already have an owner name, an OwnerId, or no owned resource are not touched.
        Add-Finding -Id '2.4' -Title 'Environments by creator' -Status Warning -Evidence @([pscustomobject]@{ Name = 'S1'; CreatedById = $jane }, [pscustomobject]@{ Name = 'S2'; CreatedById = $maker }, [pscustomobject]@{ Name = 'S3'; CreatedById = '' })
        Add-Finding -Id '2.4' -Title 'Environments with a creator name' -Status Warning -Evidence @([pscustomobject]@{ Name = 'S1'; CreatedById = $jane; CreatedBy = 'Jane Doe' })
        Add-Finding -Id '7.4' -Title 'Apps already named' -Status Warning -Evidence @([pscustomobject]@{ App = 'A1'; Environment = 'Contoso Prod'; Owner = 'Jane Doe'; OwnerId = $jane })
        Add-Finding -Id '2.3' -Title 'Settings' -Status Info -Evidence @([pscustomobject]@{ Setting = 'Environment creation'; Value = 'Admins only' })
        Add-Finding -Id '1.1' -Title 'No evidence' -Status Pass
    }

    Initialize-OwnerCorpus
    Add-EvidenceOwnerReference
    $expectedDump = Get-EvidenceDump
    Initialize-OwnerCorpus
    Add-EvidenceOwner
    $actualDump = Get-EvidenceDump
    Assert-That ($expectedDump -ceq $actualDump) "Add-EvidenceOwner must give the same evidence as before: $(Get-FirstDifference $expectedDump $actualDump)"
    Assert-That ($actualDump -match 'Owner=Jane Doe\|OwnerId=' -and $actualDump -match 'Owner=bob@contoso.com' -and $actualDump -match 'CreatedBy=Jane Doe' -and $actualDump -match 'alice@contoso\.com') 'The corpus should reach the Owner column, an owner from the inventory and a creator.'
    Assert-That (($actualDump -split "`r?`n" | Where-Object { $_ -match 'Alice@contoso.com' }).Count -ge 1 -and ($actualDump -split "`r?`n" | Where-Object { $_ -cmatch 'Owner=Alice@contoso.com' }).Count -eq 1 -and ($actualDump -split "`r?`n" | Where-Object { $_ -cmatch 'Owner=alice@contoso.com' }).Count -eq 1) 'Two names that differ only by case should each keep the case they were written in.'
    Add-EvidenceOwner
    Assert-That ((Get-EvidenceDump) -ceq $actualDump) 'Running Add-EvidenceOwner again must change nothing.'

    # The accounts that still need a name: the same list, in the same order, in the one call to Graph.
    Initialize-OwnerCorpus
    $expectedIds = @(Get-EvidenceLookupIdReference)
    $script:Captured = $null
    function Get-AccessTokenFor { param([string]$Resource) 'fake-token' }
    function Invoke-WebRequest {
        [CmdletBinding()]
        param([string]$Uri, [string]$Method = 'GET', $Headers, [switch]$UseBasicParsing, $Body, $ContentType, [int]$TimeoutSec)
        $script:Captured = @(($Body | ConvertFrom-Json).ids)
        [pscustomobject]@{ StatusCode = 200; Content = '{"value":[]}' }
    }
    Resolve-EvidenceOwnerName
    Assert-That ($expectedIds.Count -ge 2 -and ($expectedIds -join ',') -ceq (@($script:Captured) -join ',')) "Resolve-EvidenceOwnerName must look up the same accounts in the same order (expected $($expectedIds -join ', '); asked for $(@($script:Captured) -join ', '))."
    Remove-Item Function:\Invoke-WebRequest, Function:\Get-AccessTokenFor -ErrorAction SilentlyContinue

    # A function call per row costs more than the work in it, so the tables must be read without one.
    $script:Calls = @{ 'Get-EvidenceRowOwnerId' = 0; 'Resolve-OwnerLabel' = 0 }
    $inner = @{}
    foreach ($name in $script:Calls.Keys) { $inner[$name] = (Get-Command $name -CommandType Function).ScriptBlock }
    function Get-EvidenceRowOwnerId { param($Row, [string]$Kind, $Index) $script:Calls['Get-EvidenceRowOwnerId']++; & $inner['Get-EvidenceRowOwnerId'] -Row $Row -Kind $Kind -Index $Index }
    function Resolve-OwnerLabel { param($Id) $script:Calls['Resolve-OwnerLabel']++; & $inner['Resolve-OwnerLabel'] $Id }
    $script:Findings.Clear(); $script:OwnerNames.Clear(); $script:OwnerNames[$jane] = 'Jane Doe'
    $manyOwner = @(1..200 | ForEach-Object { [pscustomobject]@{ App = "App $_"; Environment = 'Contoso Prod'; Owner = @($jane, $bob, $gone)[$_ % 3] } })
    $manyAgents = @(1..200 | ForEach-Object { [pscustomobject]@{ Agent = "Agent $_"; Environment = 'Contoso Prod' } })
    $script:AgentView = @(1..200 | ForEach-Object { [pscustomobject]@{ Agent = "Agent $_"; Environment = 'Contoso Prod'; Owner = @($jane, $bob)[$_ % 2] } })
    Add-Finding -Id '7.4' -Title 'Many apps' -Status Warning -Evidence $manyOwner
    Add-Finding -Id '9.4' -Title 'Many agents' -Status Warning -Evidence $manyAgents
    Add-EvidenceOwner
    Assert-That ($script:Calls['Get-EvidenceRowOwnerId'] -eq 0) "Add-EvidenceOwner should read object rows without a function call per row (called Get-EvidenceRowOwnerId $($script:Calls['Get-EvidenceRowOwnerId']) times for 400 rows)."
    Assert-That ($script:Calls['Resolve-OwnerLabel'] -le 8) "Add-EvidenceOwner should label each distinct account once (called Resolve-OwnerLabel $($script:Calls['Resolve-OwnerLabel']) times for 400 rows)."
    Assert-That (@($script:Findings[0].Evidence | Where-Object { $_.Owner -eq 'Jane Doe' }).Count -gt 0 -and @($script:Findings[1].Evidence | Where-Object { $_.Owner }).Count -eq 200) 'The many-row tables should still get their owner names.'
    foreach ($name in $script:Calls.Keys) { Set-Item -Path "Function:\$name" -Value $inner[$name] }

    # The time the per-row code and the current code take for the same rows (information only).
    $guids = 1..40 | ForEach-Object { '{0:x8}-0000-4000-8000-{1:x12}' -f $_, ($_ * 7919) }
    for ($i = 0; $i -lt 30; $i++) { $script:OwnerNames[$guids[$i]] = "Person $i" }
    function Initialize-OwnerBench {
        $script:Findings.Clear()
        for ($t = 0; $t -lt 108; $t++) { Add-Finding -Id "7.$($t + 1)" -Title "Table $t" -Status Info -Evidence @(1..25 | ForEach-Object { [pscustomobject]@{ Name = "Item $_"; Environment = "Environment $($_ % 7)"; Owner = $guids[($_ + $t) % 40]; Modified = '2026-01-02T03:04:05Z'; Count = $_ } }) }
    }
    Initialize-OwnerBench
    $ownerRef = (Measure-Command { Add-EvidenceOwnerReference }).TotalMilliseconds
    $refDump = Get-EvidenceDump
    Initialize-OwnerBench
    $ownerNew = (Measure-Command { Add-EvidenceOwner }).TotalMilliseconds
    Assert-That ($refDump -ceq (Get-EvidenceDump)) 'The 2,700-row owner tables must match the reference.'
    Write-Output ('2,700 evidence rows (108 owner tables) on {0} {1}: Add-EvidenceOwner {2:N0} ms before, {3:N0} ms now.' -f $PSVersionTable.PSEdition, $PSVersionTable.PSVersion, $ownerRef, $ownerNew)
}
finally { Remove-Item -Recurse -Force $work -ErrorAction SilentlyContinue }

if ($failures.Count -gt 0) {
    $failures | ForEach-Object { Write-Output "FAIL: $_" }
    throw "$($failures.Count) of $checks output fast path checks failed."
}
Write-Output "PASS: $checks output fast path checks."
