<#
.SYNOPSIS
    Tests the opt-in checkpoint and resume feature (-CheckpointPath and -ResumeFrom): what is saved, how it is read back, what is refused and that a resumed run gives the results of an uninterrupted one.
.DESCRIPTION
    Part 1 loads Invoke-PPCSReview.ps1 without a tenant (PPCS_DOTSOURCE) and checks, with made-up results, that:
      1. every kind of value the steps produce reads back as the same type and value (text that looks like a date, control characters, 64-bit numbers, dates, ordered
         dictionaries, property order, a property called Headers is not saved), and a value of another type is refused instead of saved;
      2. a checkpoint file is treated as untrusted input: an unknown tag, a wrong shape, a number or date out of range, a nesting deeper than the limit, too many values, a
         text that is too long, an oversized or malformed manifest and a file name with a path in it are refused, and text that looks like code is only text;
      3. the parameter rules (a folder inside the output folder, an existing checkpoint, a folder that is not empty, both parameters with different folders) and the
         refusals for another script version, redaction setting, scope parameters and tenant;
      4. parts are written whole (no temporary file stays, only the latest state file is kept), Save-Checkpoint never stops the run when it cannot save, a restore puts back
         exactly what was saved, and Clear-Checkpoint deletes only the files a checkpoint is made of;
      5. every script-scope variable that a function writes is either saved by the checkpoint or on the list of variables that are not results (sign-in, the checklist, what the
         report writers keep), so a new step that keeps a result in a new variable fails here until it is added to the checkpoint.
    Part 2 runs the real script against the end-to-end mock (tools\EndToEndMock.ps1) in separate processes: a run that is stopped abruptly part-way through the steps
    leaves a checkpoint, -ResumeFrom skips the steps that were done, makes fewer API calls, writes the same findings as an uninterrupted run and deletes the checkpoint, and a
    checkpoint is refused for another redaction setting, tenant, scope parameter or script version, and when a part is damaged or holds an unknown tag.
    It exits with code 1 when anything is wrong. It needs PowerShell 7 and runs in CI on PowerShell 7; part 2 starts the real script in the same PowerShell that runs the test.
.EXAMPLE
    .\tools\Test-Checkpoint.ps1
#>
#requires -Version 7.0
[CmdletBinding()]
param([string]$ScriptPath)

$ErrorActionPreference = 'Stop'
# $PSScriptRoot is not set yet while parameter defaults are evaluated on Windows PowerShell 5.1, so defaults are resolved here.
$toolsDir = if ($PSScriptRoot) { $PSScriptRoot } else { Split-Path -Parent $MyInvocation.MyCommand.Path }
if (-not $ScriptPath) { $ScriptPath = Join-Path (Split-Path -Parent $toolsDir) 'Invoke-PPCSReview.ps1' }
$ScriptPath = (Resolve-Path -LiteralPath $ScriptPath).Path
$hostExe = (Get-Process -Id $PID).Path

$env:PPCS_DOTSOURCE = '1'
. $ScriptPath 3>$null
$script:Auth.TenantGuid = '11111111-2222-4333-8444-555555555555'

$failures = New-Object System.Collections.Generic.List[string]
$checks = 0
function Assert-That {
    param([bool]$Condition, [string]$Message)
    $script:checks++
    if (-not $Condition) { $script:failures.Add($Message) }
}
function Assert-Throws {
    param([scriptblock]$Action, [string]$Pattern, [string]$Message)
    $script:checks++
    $text = $null
    try { & $Action | Out-Null } catch { $text = $_.Exception.Message }
    if ($null -eq $text) { $script:failures.Add("$Message (nothing was refused)") }
    elseif ($Pattern -and $text -notmatch $Pattern) { $script:failures.Add("$Message (refused with: $text)") }
}

$root = Join-Path ([System.IO.Path]::GetTempPath()) ('ppcs-checkpoint-' + [guid]::NewGuid().ToString('N'))
New-Item -ItemType Directory -Force $root | Out-Null

# ---- the round trip of a value through the writer, the JSON parser and the reader
function Convert-RoundTrip {
    param($Value)
    $sb = New-Object System.Text.StringBuilder
    Add-CheckpointValue $sb $Value 0 'test'
    $parsed = ('{"v":' + $sb.ToString() + '}') | ConvertFrom-Json -Depth 100
    $script:CheckpointBudget = @{ Nodes = 0 }
    return , (ConvertFrom-CheckpointNode $parsed.v 0)
}
function Compare-Value {
    param($A, $B, [string]$Path = '$')
    if ($null -eq $A -or $null -eq $B) { if ($null -eq $A -and $null -eq $B) { return '' }; return "$Path : one side is null" }
    if ($A.GetType().FullName -ne $B.GetType().FullName) { return "$Path : type $($A.GetType().FullName) became $($B.GetType().FullName)" }
    if ($A -is [string]) { if ($A -ceq $B) { return '' } else { return "$Path : '$A' became '$B'" } }
    if ($A -is [double] -and [double]::IsNaN($A)) { if ([double]::IsNaN($B)) { return '' } else { return "$Path : NaN changed" } }
    if ($A -is [datetime]) { if ($A.Ticks -eq $B.Ticks -and $A.Kind -eq $B.Kind) { return '' } else { return "$Path : date $($A.ToString('o')) became $($B.ToString('o'))" } }
    if ($A -is [System.Collections.IDictionary]) {
        $ka = @($A.Keys | ForEach-Object { [string]$_ }); $kb = @($B.Keys | ForEach-Object { [string]$_ })
        if ($A -is [System.Collections.Specialized.OrderedDictionary]) { if (($ka -join '|') -cne ($kb -join '|')) { return "$Path : keys $($ka -join ',') became $($kb -join ',')" } }
        elseif ((($ka | Sort-Object) -join '|') -cne (($kb | Sort-Object) -join '|')) { return "$Path : keys $($ka -join ',') became $($kb -join ',')" }
        foreach ($k in $ka) { $r = Compare-Value $A[$k] $B[$k] "$Path[$k]"; if ($r) { return $r } }
        return ''
    }
    if ($A -is [System.Collections.IEnumerable]) {
        $la = @($A); $lb = @($B)
        if ($la.Count -ne $lb.Count) { return "$Path : $($la.Count) items became $($lb.Count)" }
        for ($i = 0; $i -lt $la.Count; $i++) { $r = Compare-Value $la[$i] $lb[$i] "$Path[$i]"; if ($r) { return $r } }
        return ''
    }
    if ($A -is [pscustomobject]) {
        $na = @($A.PSObject.Properties.Name); $nb = @($B.PSObject.Properties.Name)
        if (($na -join '|') -cne ($nb -join '|')) { return "$Path : properties $($na -join ',') became $($nb -join ',')" }
        foreach ($n in $na) { $r = Compare-Value $A.$n $B.$n "$Path.$n"; if ($r) { return $r } }
        return ''
    }
    if ($A -eq $B) { return '' } else { return "$Path : $A became $B" }
}

# ---- 1. every kind of value reads back as the same type and value
$list = New-Object System.Collections.ArrayList
[void]$list.Add('a'); [void]$list.Add(2); [void]$list.Add($null)
$ordered = [ordered]@{ Zeta = 1; Alpha = 'two'; Mid = [ordered]@{ Inner = @(1, 2) } }
$note = [pscustomobject]@{ Name = 'call'; Ok = $false }
Add-Member -InputObject $note -NotePropertyName Expected -NotePropertyValue $true
$textSet = New-Object 'System.Collections.Generic.HashSet[string]'; [void]$textSet.Add('aaaa-0001'); [void]$textSet.Add('Mixed-Case'); [void]$textSet.Add('2026-01-02')
$textSetIgnoringCase = New-Object 'System.Collections.Generic.HashSet[string]' ([StringComparer]::OrdinalIgnoreCase); [void]$textSetIgnoringCase.Add('Mixed-Case'); [void]$textSetIgnoringCase.Add('other')
$corpus = [ordered]@{
    'property names that differ only by case' = @([pscustomobject]@{ Id = 1; Type = 'a' }, [pscustomobject]@{ id = 2; type = 'b' }, [pscustomobject]@{ ID = 3; TYPE = 'c' })
    'null' = $null; 'empty string' = ''; 'plain' = 'Plain text'; 'quotes and backslash' = 'a "quoted" \ back/slash'; 'control' = "tab`there`nnew`r" + [char]1 + [char]31 + 'end'
    'unicode' = ('caf' + [char]0xE9 + ' ' + [char]0x2603 + ' ' + [char]::ConvertFromUtf32(0x1F600)); 'code-like' = '$(Get-Date); calc.exe `r`n ${env:PATH} ''; Remove-Item *'; 'html' = '<script>alert(1)</script>'
    'date text' = '2026-01-02'; 'iso text' = '2026-01-02T03:04:05Z'; 'date time text' = '2026-01-02 03:04:05'; 'ms date text' = '/Date(1700000000000)/'; 'short dash' = 'abcd-efgh'
    'int' = 7; 'negative int' = -5; 'max int' = [int]::MaxValue; 'min int' = [int]::MinValue; 'long' = [long]5000000000; 'max long' = [long]::MaxValue; 'double' = 1.5; 'sum' = (0.1 + 0.2); 'nan' = [double]::NaN; 'infinity' = [double]::PositiveInfinity
    'decimal' = [decimal]1.25; 'max decimal' = [decimal]::MaxValue; 'true' = $true; 'false' = $false
    'utc date' = [datetime]::SpecifyKind([datetime]'2026-03-04T05:06:07.1234567', [DateTimeKind]::Utc); 'local date' = [datetime]::SpecifyKind([datetime]'2026-03-04T05:06:07', [DateTimeKind]::Local); 'unspecified date' = [datetime]'2026-03-04'
    'guid' = [guid]'3f2b6d1a-0000-4000-8000-0123456789ab'; 'timespan' = [timespan]::FromSeconds(93784.5); 'absolute uri' = [uri]'https://contoso.example/a/b?x=1'; 'relative uri' = [uri]::new('a/b', [UriKind]::Relative)
    'empty array' = @(); 'one item' = @(, 'x'); 'mixed array' = @(1, 'a', $null, $true, 2.5); 'nested array' = @(@(1, 2), @('a')); 'string array' = [string[]]@('a', 'b'); 'array list' = $list; 'empty list' = (New-Object System.Collections.ArrayList)
    'hashtable' = @{ one = 1; 'date key' = 'x'; '2026-01-01' = 'a date as a key'; nested = @{ list = @(1, 2) } }; 'ordered' = $ordered; 'object' = [pscustomobject][ordered]@{ Zeta = 1; Alpha = $null; Beta = @{ a = 1 }; Gamma = @([pscustomobject]@{ X = 'y' }) }; 'note property' = $note
    'set of text' = $textSet; 'set of text that ignores case' = $textSetIgnoringCase; 'empty set of text' = (New-Object 'System.Collections.Generic.HashSet[string]'); 'set inside an object' = [pscustomobject]@{ Applies = $textSet; Name = 'p' }
}
foreach ($name in $corpus.Keys) {
    $original = $corpus[$name]
    $back = $null; $problem = ''
    try { $back = Convert-RoundTrip $original; $problem = Compare-Value $original $back } catch { $problem = "the round trip failed: $($_.Exception.Message)" }
    Assert-That (-not $problem) "A value ($name) should read back as the same type and value: $problem"
}
$withHeaders = [pscustomobject]@{ Ok = $true; Data = @(1); Headers = @{ 'Set-Cookie' = 'secret=1'; 'Retry-After' = '5' } }
$sb = New-Object System.Text.StringBuilder; Add-CheckpointValue $sb $withHeaders 0 'test'
Assert-That ($sb.ToString() -notmatch 'secret|Retry-After|Set-Cookie') 'A property called Headers should never be written.'
$headersBack = Convert-RoundTrip $withHeaders
Assert-That ($null -eq $headersBack.Headers -and $headersBack.Ok -eq $true) 'The Headers property should read back as empty and the rest unchanged.'
$setBack = $null; $setIgnoringCaseBack = $null; $setProblem = ''
try { $setBack = Convert-RoundTrip $textSet; $setIgnoringCaseBack = Convert-RoundTrip $textSetIgnoringCase } catch { $setProblem = "the round trip failed: $($_.Exception.Message)" }
Assert-That (-not $setProblem -and $setBack.Contains('Mixed-Case') -and -not $setBack.Contains('mixed-case') -and $setIgnoringCaseBack.Contains('MIXED-CASE') -and $setIgnoringCaseBack.Contains('OTHER')) "A set of text should keep how it compares: case-sensitive stays case-sensitive and ignoring case stays ignoring case. $setProblem"
foreach ($bad in @(@('a regular expression', [regex]'a'), @('a script block', { 1 }), @('a generic list', (New-Object 'System.Collections.Generic.List[int]')), @('an int key', @{ 1 = 'a' }), @('a version', [version]'1.2'), @('a byte', [byte]1), @('an object that holds a file', [pscustomobject]@{ F = (Get-Item -LiteralPath $ScriptPath) }), @('a set of numbers', (New-Object 'System.Collections.Generic.HashSet[int]')), @('a set that compares another way', (New-Object 'System.Collections.Generic.HashSet[string]' ([StringComparer]::InvariantCultureIgnoreCase))))) {
    Assert-Throws { $sb = New-Object System.Text.StringBuilder; Add-CheckpointValue $sb $bad[1] 0 'test' } 'cannot be saved' "A value that is $($bad[0]) should be refused, not saved."
}
$deep = 1; for ($i = 0; $i -lt 60; $i++) { $deep = , $deep }
Assert-Throws { $sb = New-Object System.Text.StringBuilder; Add-CheckpointValue $sb $deep 0 'test' } 'nested more than' 'A value nested deeper than the limit should be refused when it is written.'

# ---- 2. a checkpoint file is untrusted input
function Read-Node {
    param([string]$Json)
    $script:CheckpointBudget = @{ Nodes = 0 }
    $parsed = ('{"v":' + $Json + '}') | ConvertFrom-Json -Depth 100
    ConvertFrom-CheckpointNode $parsed.v 0
}
$crafted = [ordered]@{
    'an unknown tag' = '["zzz",1]'; 'a tag that names a type' = '["System.Diagnostics.Process","calc"]'; 'a script block tag' = '["sb","calc.exe"]'; 'an object instead of a tagged value' = '{"a":1}'
    'a list that is text' = '["a","text"]'; 'a collection that is a number' = '["p",5]'; 'a pair that is not a pair' = '["p",[["a"]]]'; 'a pair with three items' = '["p",[["a",1,2]]]'; 'a name that is a number' = '["p",[[1,2]]]'; 'an empty name' = '["p",[["",1]]]'
    'a number of a made-up type' = '["n","evil","1"]'; 'a number that is not a number' = '["n","i64","abc"]'; 'a number with a missing text' = '["n","i64"]'; 'a date that is out of range' = '["d","99999999999999999999",0]'; 'a date with a made-up kind' = '["d","5",7]'
    'an ID that is not an ID' = '["g","not a guid"]'; 'a text with the wrong shape' = '["s",5]'; 'an integer that is too large' = '99999999999'; 'a time span that is text' = '["t","soon"]'
    'a set that is text' = '["hs","text"]'; 'a set that holds a number' = '["hs",[1]]'; 'a set that holds an empty value' = '["hsi",[null]]'; 'a set without items' = '["hs"]'; 'a set that holds a list' = '["hs",[["a",[]]]]'
}
foreach ($name in $crafted.Keys) {
    $json = $crafted[$name]
    Assert-Throws { Read-Node $json } '' "A checkpoint with $name should be refused."
}
$nest = '1'; for ($i = 0; $i -lt 45; $i++) { $nest = '["a",[' + $nest + ']]' }
Assert-Throws { Read-Node $nest } 'nested more deeply' 'A checkpoint nested deeper than the limit should be refused.'
$limitsBackup = $script:CheckpointLimits.Clone()
try {
    $script:CheckpointLimits.Nodes = 5
    Assert-Throws { Read-Node '["a",[1,2,3,4,5,6,7,8]]' } 'more values' 'A checkpoint with more values than the limit should be refused.'
    $script:CheckpointLimits.Nodes = $limitsBackup.Nodes
    $script:CheckpointLimits.String = 10
    Assert-Throws { Read-Node ('"' + ('x' * 20) + '"') } 'longer than' 'A text longer than the limit should be refused.'
}
finally { foreach ($k in $limitsBackup.Keys) { $script:CheckpointLimits[$k] = $limitsBackup[$k] } }
$code = Convert-RoundTrip '$(Get-Date) ; ${env:OS} ; calc.exe'
Assert-That ($code -ceq '$(Get-Date) ; ${env:OS} ; calc.exe') 'Text that looks like code should come back as the same text.'

# ---- 3. the manifest and the parameter rules
function New-Manifest {
    param([hashtable]$Change = @{}, [string[]]$Remove = @())
    $m = [ordered]@{
        Format = 'ppcs-checkpoint'; Schema = 1; ScriptVersion = $ScriptVersion; TenantId = [string]$script:Auth.TenantGuid; Redact = $false
        Fingerprint = 'a' * 64; Created = '639000000000000000'; Updated = '639000000000000000'; Inventory = 'inventory.json'; State = 'state-001.json'
        Steps = @([ordered]@{ Label = '(inventory)'; Delta = 'delta-001.json' })
    }
    foreach ($k in $Change.Keys) { $m[$k] = $Change[$k] }
    foreach ($k in $Remove) { $m.Remove($k) }
    return $m
}
function Write-Manifest {
    param([string]$Dir, $Manifest)
    New-Item -ItemType Directory -Force $Dir | Out-Null
    [System.IO.File]::WriteAllText((Join-Path $Dir 'ppcs-checkpoint.json'), (ConvertTo-Json -InputObject $Manifest -Depth 5), (New-Object System.Text.UTF8Encoding($false)))
}
$mdir = Join-Path $root 'manifest'
Write-Manifest $mdir (New-Manifest)
$ok = Read-CheckpointManifest $mdir
Assert-That ($ok.ScriptVersion -ceq $ScriptVersion -and @($ok.Steps).Count -eq 1) 'A valid manifest should be accepted.'
$badManifests = [ordered]@{
    'another format' = @{ Format = 'something' }; 'another schema' = @{ Schema = 2 }; 'a script version that is not a version' = @{ ScriptVersion = '1.2.3; calc' }
    'a tenant that is not an ID' = @{ TenantId = 'contoso' }; 'a redact flag that is text' = @{ Redact = 'no' }; 'a fingerprint that is short' = @{ Fingerprint = 'abc' }; 'an inventory file with a path' = @{ Inventory = '..\evil.json' }
    'a state file with a path' = @{ State = '..\state-001.json' }; 'a state file with a drive' = @{ State = 'C:\Windows\state-001.json' }; 'a state file with another name' = @{ State = 'inventory.json' }; 'no steps' = @{ Steps = @() }
    'a step with a path' = @{ Steps = @([ordered]@{ Label = 'x'; Delta = '..\delta-001.json' }) }; 'a step with no label' = @{ Steps = @([ordered]@{ Label = ''; Delta = 'delta-001.json' }) }; 'a time that is a date' = @{ Updated = '2026-01-01T00:00:00Z' }
}
foreach ($name in $badManifests.Keys) {
    $d = Join-Path $root ('manifest-' + [guid]::NewGuid().ToString('N'))
    Write-Manifest $d (New-Manifest $badManifests[$name])
    Assert-Throws { Read-CheckpointManifest $d } 'not valid' "A manifest with $name should be refused."
}
$many = Join-Path $root 'manifest-many'
Write-Manifest $many (New-Manifest @{ Steps = @(1..250 | ForEach-Object { [ordered]@{ Label = "step $_"; Delta = ('delta-{0:D3}.json' -f $_) } }) })
Assert-Throws { Read-CheckpointManifest $many } 'not valid' 'A manifest with more steps than a review has should be refused.'
$notJson = Join-Path $root 'manifest-text'; New-Item -ItemType Directory -Force $notJson | Out-Null; [System.IO.File]::WriteAllText((Join-Path $notJson 'ppcs-checkpoint.json'), 'this is not json {')
Assert-Throws { Read-CheckpointManifest $notJson } 'not valid JSON' 'A manifest that is not JSON should be refused.'
$big = Join-Path $root 'manifest-big'; New-Item -ItemType Directory -Force $big | Out-Null; [System.IO.File]::WriteAllText((Join-Path $big 'ppcs-checkpoint.json'), ('{"a":"' + ('x' * (2MB)) + '"}'))
Assert-Throws { Read-CheckpointManifest $big } 'more than a review can produce' 'A manifest larger than the limit should be refused before it is read.'
Assert-Throws { Read-CheckpointManifest (Join-Path $root 'nothing-here') } 'no checkpoint' 'A folder with no manifest should be refused.'

$out = Join-Path $root 'output'
New-Item -ItemType Directory -Force $out | Out-Null
$OutputPath = $out
$CheckpointPath = $null; $ResumeFrom = $null
Initialize-CheckpointRun 6>$null
Assert-That ($null -eq $script:Checkpoint) 'Without -CheckpointPath and -ResumeFrom nothing is set up.'
$CheckpointPath = Join-Path $out 'inside'
Assert-Throws { Initialize-CheckpointRun 6>$null } 'inside the output folder' 'A checkpoint folder inside the output folder should be refused.'
$CheckpointPath = $out
Assert-Throws { Initialize-CheckpointRun 6>$null } 'inside the output folder' 'The output folder itself should be refused as the checkpoint folder.'
$CheckpointPath = Join-Path $root 'new-checkpoint'; $ResumeFrom = Join-Path $root 'another-folder'
Assert-Throws { Initialize-CheckpointRun 6>$null } 'continues the checkpoint in its own folder' 'Both parameters with different folders should be refused.'
$ResumeFrom = $null
$file = Join-Path $root 'a-file.txt'; 'x' | Set-Content $file
$CheckpointPath = $file
Assert-Throws { Initialize-CheckpointRun 6>$null } 'not a folder' 'A file where the checkpoint folder should be is refused.'
$full = Join-Path $root 'full-folder'; New-Item -ItemType Directory -Force $full | Out-Null; 'x' | Set-Content (Join-Path $full 'mine.txt')
$CheckpointPath = $full
Assert-Throws { Initialize-CheckpointRun 6>$null } 'not empty' 'A folder that holds other files should be refused.'
$fresh = Join-Path $root 'fresh-checkpoint'
$CheckpointPath = $fresh
Initialize-CheckpointRun 6>$null
Assert-That ($script:Checkpoint -and -not $script:Checkpoint.Resume -and (Test-Path -LiteralPath $fresh -PathType Container) -and $script:Checkpoint.Done.Count -eq 0) 'A new empty folder should start a new checkpoint.'
Write-Manifest $fresh (New-Manifest)
Assert-Throws { Initialize-CheckpointRun 6>$null } 'already a checkpoint' 'A folder that already holds a checkpoint should not be started over.'

$CheckpointPath = $null
$fp = Get-CheckpointFingerprint
$resumeDir = Join-Path $root 'resume'
$cases = @(
    @{ Name = 'another script version'; Change = @{ ScriptVersion = '0.0.1' }; Pattern = 'version 0\.0\.1' }
    @{ Name = 'another redaction setting'; Change = @{ Redact = $true }; Pattern = 'with -Redact' }
    @{ Name = 'other scope parameters'; Change = @{ Fingerprint = ('b' * 64) }; Pattern = 'scope or limit parameters' }
)
foreach ($c in $cases) {
    $change = @{ Fingerprint = $fp }; foreach ($k in $c.Change.Keys) { $change[$k] = $c.Change[$k] }
    Remove-Item $resumeDir -Recurse -Force -ErrorAction SilentlyContinue
    Write-Manifest $resumeDir (New-Manifest $change)
    $ResumeFrom = $resumeDir
    Assert-Throws { Initialize-CheckpointRun 6>$null } $c.Pattern "A checkpoint made with $($c.Name) should be refused."
}
Remove-Item $resumeDir -Recurse -Force -ErrorAction SilentlyContinue
Write-Manifest $resumeDir (New-Manifest @{ Fingerprint = $fp; Steps = @([ordered]@{ Label = '(inventory)'; Delta = 'delta-001.json' }, [ordered]@{ Label = 'Environments'; Delta = 'delta-002.json' }) })
$ResumeFrom = $resumeDir
Initialize-CheckpointRun 6>$null
Assert-That ($script:Checkpoint.Resume -and $script:Checkpoint.Done.Contains('Environments') -and $script:Checkpoint.Done.Count -eq 2) 'A matching checkpoint should be accepted and list its finished steps.'
$script:Auth.TenantGuid = '99999999-2222-4333-8444-555555555555'
Assert-Throws { Restore-Checkpoint } 'another tenant' 'A checkpoint made for another tenant should be refused.'
$script:Auth.TenantGuid = '11111111-2222-4333-8444-555555555555'
$ResumeFrom = $null
$fingerprintBefore = Get-CheckpointFingerprint
$StaleDays = $StaleDays + 1
Assert-That ((Get-CheckpointFingerprint) -ne $fingerprintBefore) 'A scope or limit parameter should change the fingerprint.'
$StaleDays = $StaleDays - 1
Assert-That ((Get-CheckpointFingerprint) -eq $fingerprintBefore) 'The fingerprint should be the same for the same parameters.'

# ---- 4. save, restore and remove
# A small made-up set of data policies, advanced connector policies and environments, turned into the model that the Data policies page is built from (it holds sets of text).
function New-PolicyFixture {
    $e1 = 'default-aaaaaaaa-0000-0000-0000-000000000001'; $e2 = 'e0000000-0000-0000-0000-000000000002'; $g1 = '11111111-1111-1111-1111-111111111111'
    $env = {
        param($Id, $Name, $Type, $Managed, $GroupId, $Group)
        [pscustomobject]@{ Id = $Id; Name = $Name; Type = $Type; IsManaged = $Managed; GroupId = $GroupId; Group = $Group; CreatedById = ''; CreatedAt = '2025-01-01'; Url = ''; DataverseId = ''; SecurityGroupId = ''; Apps = 1; Flows = 1; Agents = 1; Sites = 0; Retention = 'P7D'; State = 'Ready'; Geo = 'US'; Location = 'unitedstates' }
    }
    $envMap = @{}
    foreach ($e in @((& $env $e1 'Default env' 'Default' $false '' ''), (& $env $e2 'Prod env' 'Production' $true $g1 'Prod zone'))) { $envMap[$e.Id] = $e }
    $catalog = @{}
    foreach ($k in 'shared_sharepointonline', 'shared_gmail') { $catalog[$k] = [pscustomobject]@{ ConnectorId = $k; Publisher = 'Microsoft'; Tier = 'Standard'; Deprecated = $false; Name = $k } }
    $group = {
        param($Class, $Ids)
        [pscustomobject]@{ classification = $Class; connectors = @($Ids | ForEach-Object { [pscustomobject]@{ id = "/providers/Microsoft.PowerApps/apis/$_"; name = $_; type = 'x' } }) }
    }
    $policy = {
        param($Name, $Scope, $EnvIds, $Default, $Groups)
        [pscustomobject]@{ name = ('pol-' + ($Name -replace '\W', '').ToLower()); properties = [pscustomobject][ordered]@{ displayName = $Name; environmentType = $Scope; defaultConnectorsClassification = $Default; environments = @($EnvIds | ForEach-Object { [pscustomobject]@{ name = $_ } }); connectorGroups = @($Groups) } }
    }
    $classic = @(
        (& $policy 'Baseline' 'ExceptEnvironments' @($e2) 'General' @((& $group 'Confidential' @('shared_sharepointonline')), (& $group 'Blocked' @('shared_gmail'))))
        (& $policy 'Default only' 'OnlyEnvironments' @('Default-AAAAAAAA-0000-0000-0000-000000000001') 'Blocked' @((& $group 'Confidential' @('shared_gmail'))))
    )
    $allowed = [pscustomobject][ordered]@{ AllowedConnector = '/providers/Microsoft.PowerApps/apis/shared_sharepointonline'; AllowedActionsMode = 'AllAllowed'; AllowedConnectionTypesMode = 'AllAllowed' }
    $acps = @([pscustomobject]@{ id = 'acp-1'; name = 'Zone ACP'; lastModified = '2026-02-02T00:00:00Z'; ruleSets = @([pscustomobject]@{ id = 'ConnectorManagement'; version = '1.0'; inputs = [pscustomobject]@{ AllowedConnectorList = @($allowed) } }) })
    $assignments = @([pscustomobject]@{ policyId = 'acp-1'; resourceId = $g1; resourceType = 'EnvironmentGroup'; ruleSetCount = 1 })
    return (ConvertTo-PolicyModel -ClassicRows $classic -AcpRows $acps -AssignmentRows $assignments -EnvMap $envMap -Catalog $catalog -GroupNames @{ $g1 = 'Prod zone' })
}
function Reset-ResultState {
    $script:Findings.Clear(); $script:ApiLog.Clear(); $script:Limitations.Clear()
    $script:Kpi = [ordered]@{}; $script:EnvFacts = @{}; $script:EnvMap = @{}; $script:AgentView = @(); $script:DeepAgentRows = @(); $script:AgentAccess = @{}; $script:OrphanedAssets = @(); $script:AgentCredits = @{}
    $script:OwnerNames = @{}; $script:OwnerUpns = @{}; $script:OwnerState = @{}; $script:OwnerCandidates = @(); $script:OwnerLookupFailed = $false; $script:AdvisorData = @{}; $script:Usage = [ordered]@{}; $script:UsageLastUsed = @{}
    $script:AdminPrincipalIds = @{}; $script:DvTeams = @{}; $script:DvTeamMembers = @{}; $script:DvMemberFailures = @{}; $script:DvLimitNoted = $false; $script:DvNoUrlNoted = $false; $script:Inventory = $null
    $script:CoverageRecords.Clear(); $script:DataPolicyResult = $null; $script:PolicyModel = $null
    $script:EmptyInventory = $false; $script:InventoryRefused = 0; $script:InventoryFailed = $false
    $script:AccessRows.Clear(); $script:AccessSource = @{}; $script:AccessEnvRead = @{}; $script:OwnerInfo = @{ Ran = $false; Checked = @{}; Apps = @{} }; $script:AppReach = $null
    Initialize-SpendState
}
function Get-ResultNames { @($script:CheckpointAppend) + @($script:CheckpointState) + @('Inventory') }
$cpDir = Join-Path $root 'saved'
Reset-ResultState
$CheckpointPath = $cpDir; $ResumeFrom = $null
Initialize-CheckpointRun 6>$null
$script:Inventory = @{
    Envs = [pscustomobject]@{ Ok = $true; Status = 200; Error = $null; Data = @([pscustomobject]@{ name = 'e1'; properties = [pscustomobject]@{ displayName = 'Contoso Prod'; createdAt = [datetime]'2026-01-02T03:04:05Z'; isManaged = $true } }); Truncated = $false; Headers = @{ Authorization = 'Bearer secret-token' } }
    Apps = [pscustomobject]@{ Ok = $false; Status = 403; Error = 'HTTP 403 Forbidden - denied'; Data = $null; Truncated = $false }
}
$script:EnvMap = @{ e1 = [pscustomobject]@{ Id = 'e1'; Name = 'Contoso Prod'; Apps = 0; CreatedAt = '2026-01-02T03:04:05Z' } }
Add-ApiLog 'Inventory: environments' 'POST' 'https://api.powerplatform.com/resourcequery' 200 $true 12 1 ''
Add-Limitation 'Inventory' 'A cap was reached.'
Save-Checkpoint '(inventory)'
Add-Finding -Id '3.2' -Title 'Environment inventory' -Status Info -Value '1 environment' -Evidence @([pscustomobject]@{ Environment = 'Contoso Prod'; Created = [datetime]'2026-01-02T03:04:05Z'; Count = 5000000000 })
$script:Kpi['Environments'] = 1; $script:Kpi['Managed environments %'] = [decimal]100
$script:EnvMap['e1'].Apps = 3
Save-Checkpoint 'Environments'
Add-Finding -Id '9.4' -Title 'Agents with no authentication' -Status Fail -Severity Critical -Evidence @([pscustomobject]@{ Agent = 'HR Bot'; Auth = 'None' })
Add-ApiLog 'Graph: owners' 'POST' 'https://graph.microsoft.com/v1.0/directoryObjects/getByIds' 403 $false 9 0 'denied' 'req-1'
Add-ExpectedApiAnswer 'Graph: owners'
$script:OwnerNames['3f2b6d1a-0000-4000-8000-0123456789ab'] = 'Avery Nguyen'; $script:AgentView = @([pscustomobject]@{ Agent = 'HR Bot'; Id = 'a1' }); $script:OwnerLookupFailed = $true
$script:Usage['TopAgents'] = [pscustomobject]@{ Title = 'Top'; Rows = @([pscustomobject]@{ Agent = 'HR Bot'; Credits = 12.5 }) }
$script:DataPolicyResult = [pscustomobject]@{ Ok = $true; Status = 200; Error = $null; Data = @([pscustomobject]@{ name = 'pol-baseline'; properties = [pscustomobject]@{ displayName = 'Baseline' } }); Truncated = $false; Headers = @{ Authorization = 'Bearer secret-token' } }
$script:PolicyModel = New-PolicyFixture
Add-CoverageRecord -Key 'dataverse' -Step 'The Dataverse checks' -Scanned 10 -Total 40 -Cap 10 -Parameter 'MaxDataverseEnvironments' -Order 'Default first.' -StepWide 6>$null
Add-CoverageRecord -Key 'settings' -Step 'Environment settings' -Scanned 4 -Total 4 -Cap 0 -Parameter 'MaxEnvironmentSettingsCalls' 6>$null
Clear-StepCoverage
Save-Checkpoint 'Copilot Studio agents'
# What was saved, as the checkpoint keeps it (a response's headers are never written). The text of a hashtable lists its keys in an order that depends on how it was built, so a restore is
# compared value by value (a dictionary by its keys, a list or an ordered dictionary in order, and the type of every value) and not as text.
$expectedValues = @{}
foreach ($n in Get-ResultNames) { $expectedValues[$n] = Convert-RoundTrip (Get-Variable -Name $n -Scope Script -ValueOnly) }
Assert-That (-not $script:Checkpoint.Disabled) 'Saving made-up results should work.'
$names = @(Get-ChildItem -LiteralPath $cpDir -File | ForEach-Object { $_.Name } | Sort-Object)
Assert-That (($names -join ',') -ceq 'delta-001.json,delta-002.json,delta-003.json,inventory.json,ppcs-checkpoint.json,state-003.json') "The folder should hold the three deltas, the inventory, the manifest and only the latest state file (got $($names -join ', '))."
$allText = (Get-ChildItem -LiteralPath $cpDir -File | ForEach-Object { [System.IO.File]::ReadAllText($_.FullName) }) -join "`n"
Assert-That ($allText -notmatch 'secret-token|Bearer|Authorization') 'No token or header should be written to the checkpoint.'
$manifest = Read-CheckpointManifest $cpDir
Assert-That ((@($manifest.Steps | ForEach-Object { $_.Label }) -join '|') -ceq '(inventory)|Environments|Copilot Studio agents' -and $manifest.State -ceq 'state-003.json' -and $manifest.TenantId -ceq [string]$script:Auth.TenantGuid) 'The manifest should list the steps in order, the latest state file and the tenant.'
$unusedTemp = @(Get-ChildItem -LiteralPath $cpDir -Filter '*.tmp')
Assert-That ($unusedTemp.Count -eq 0) 'No temporary file should stay after a save.'

Reset-ResultState
$CheckpointPath = $null; $ResumeFrom = $cpDir
Initialize-CheckpointRun 6>$null
Restore-Checkpoint 6>$null
$resumedLimitation = @($script:Limitations | Where-Object { $_.Area -eq 'Resumed run' })
Assert-That ($resumedLimitation.Count -eq 1 -and $resumedLimitation[0].Text -match 'checkpoint saved at \d{4}-\d{2}-\d{2} \d{2}:\d{2} \(UTC\)') 'A resumed run should say that the results of the finished steps are from the checkpoint time.'
$script:Limitations.RemoveAt($script:Limitations.Count - 1)
$restoredProblems = @(foreach ($n in Get-ResultNames) { $p = Compare-Value $expectedValues[$n] (Get-Variable -Name $n -Scope Script -ValueOnly) $n; if ($p) { $p } })
Assert-That ($restoredProblems.Count -eq 0) "A restore should put back exactly what was saved (every result, type and order): $($restoredProblems -join '; ')"
Assert-That ($script:Kpi -is [System.Collections.Specialized.OrderedDictionary] -and $script:Usage -is [System.Collections.Specialized.OrderedDictionary] -and $script:EnvMap -is [hashtable] -and $script:Findings -is [System.Collections.ArrayList] -and $script:Findings[0].Key -ceq 'F001') 'The restored results should keep their types.'
Assert-That ($script:CoverageRecords -is [System.Collections.ArrayList] -and $script:CoverageRecords.Count -eq 2 -and $script:PolicyModel -is [pscustomobject] -and $script:PolicyModel.Policies.Count -eq 2 -and $script:DataPolicyResult.Ok -eq $true -and $null -eq $script:DataPolicyResult.Headers) 'The scan coverage records (a list), the Data policies page model and the data policy answer (without its headers) should be restored.'
Add-CoverageRecord -Key 'dataverse' -Step 'The Dataverse checks' -Scanned 40 -Total 40 -Cap 0 -Parameter 'MaxDataverseEnvironments' 6>$null
Assert-That ($script:CoverageRecords.Count -eq 2 -and -not (@($script:CoverageRecords | Where-Object Key -eq 'dataverse')[0].Truncated)) 'A scan coverage record added after a restore should replace the one with the same key, as in an uninterrupted run.'
Clear-StepCoverage
Add-Finding -Id '7.4' -Title 'Added after the restore' -Status Warning
Assert-That ($script:Findings[$script:Findings.Count - 1].Key -ceq 'F003') 'A finding added after a restore should continue the numbering.'
Save-Checkpoint 'apps, flows, Power Pages'
$after = Read-CheckpointManifest $cpDir
Assert-That (@($after.Steps).Count -eq 4 -and $after.State -ceq 'state-004.json' -and -not (Test-Path -LiteralPath (Join-Path $cpDir 'state-003.json'))) 'A resumed run should keep adding steps to the same checkpoint and replace the state file.'

# a save that cannot be done never stops the run and leaves the last good checkpoint
$script:Kpi['bad'] = [regex]'x'
$warnings = @(Save-Checkpoint 'Dataverse (per environment)' 3>&1 | Where-Object { $_ -is [System.Management.Automation.WarningRecord] })
Assert-That ($script:Checkpoint.Disabled -and $warnings.Count -eq 1 -and "$($warnings[0].Message)" -match 'could not be saved') 'A result that cannot be saved should give one warning and stop saving, not stop the run.'
Assert-That ((Read-CheckpointManifest $cpDir).State -ceq 'state-004.json' -and @(Get-ChildItem -LiteralPath $cpDir -Filter '*.tmp').Count -eq 0) 'A failed save should leave the last good checkpoint and no temporary file.'
$script:Kpi.Remove('bad')
Save-Checkpoint 'after disabled'
Assert-That (@((Read-CheckpointManifest $cpDir).Steps).Count -eq 4) 'Nothing more should be saved once saving stopped.'

# damaged and hostile parts
function Copy-Checkpoint { param([string]$To) Remove-Item $To -Recurse -Force -ErrorAction SilentlyContinue; Copy-Item -LiteralPath $cpDir -Destination $To -Recurse }
function Test-Resume {
    param([string]$Dir, [string]$Pattern, [string]$Message)
    Reset-ResultState
    $script:Auth.TenantGuid = '11111111-2222-4333-8444-555555555555'
    $ResumeFrom = $Dir; $CheckpointPath = $null
    Initialize-CheckpointRun 6>$null
    Assert-Throws { Restore-Checkpoint 6>$null } $Pattern $Message
}
$tamper = Join-Path $root 'tamper'
Copy-Checkpoint $tamper
$delta = [System.IO.File]::ReadAllText((Join-Path $tamper 'delta-002.json'))
[System.IO.File]::WriteAllText((Join-Path $tamper 'delta-002.json'), $delta.Substring(0, [int]($delta.Length / 2)))
Test-Resume $tamper 'not valid JSON' 'A part that was cut short should be refused with a clear message.'
Copy-Checkpoint $tamper
[System.IO.File]::WriteAllText((Join-Path $tamper 'delta-002.json'), $delta.Replace('["p",', '["zzz",'))
Test-Resume $tamper 'tag it should not' 'A part with an unknown tag should be refused.'
Copy-Checkpoint $tamper
[System.IO.File]::WriteAllText((Join-Path $tamper 'state-004.json'), '{"Format":"ppcs-checkpoint-part","Values":{"Evil":["l",[]]}}')
Test-Resume $tamper 'does not know' 'A part with a result this script does not know should be refused.'
Copy-Checkpoint $tamper
Remove-Item (Join-Path $tamper 'delta-003.json')
Test-Resume $tamper '' 'A checkpoint with a missing part should be refused.'
Copy-Checkpoint $tamper
$stateText = [System.IO.File]::ReadAllText((Join-Path $tamper 'state-004.json'))
[System.IO.File]::WriteAllText((Join-Path $tamper 'state-004.json'), [regex]::Replace($stateText, '"Kpi":\["o",.*?\]\],"EnvFacts"', '"Kpi":["a",[]],"EnvFacts"'))
Test-Resume $tamper 'Kpi is not a' 'A result of another kind than the script keeps should be refused.'
Copy-Checkpoint $tamper
$deltaText = [System.IO.File]::ReadAllText((Join-Path $tamper 'delta-002.json'))
[System.IO.File]::WriteAllText((Join-Path $tamper 'delta-002.json'), $deltaText.Replace('"Status"', '"Other"'))
Test-Resume $tamper 'finding in the checkpoint' 'A finding without a status should be refused.'

# a result that starts as nothing may come back as an object (the Data policies page and the answer it is built from), and as nothing else
$kindDir = Join-Path $root 'kind'
Reset-ResultState
$CheckpointPath = $kindDir; $ResumeFrom = $null
Initialize-CheckpointRun 6>$null
$script:Inventory = @{}
$script:PolicyModel = 'text instead of an object'
Save-Checkpoint '(inventory)'
Assert-That (-not $script:Checkpoint.Disabled) 'A made-up result of the wrong kind should still be written (it is refused when it is read).'
Test-Resume $kindDir 'PolicyModel is not a' 'A Data policies page that is text instead of an object should be refused.'
$CheckpointPath = $null

# ---- 4b. the Data policies page and its files read back exactly
$policyModel = New-PolicyFixture
$policyProblem = ''
$policyBack = $null
try { $policyBack = Convert-RoundTrip $policyModel; $policyProblem = Compare-Value $policyModel $policyBack } catch { $policyProblem = "the round trip failed: $($_.Exception.Message)" }
Assert-That (-not $policyProblem) "The model of the Data policies page (it holds sets of text) should read back as the same values: $policyProblem"
$policyA = Join-Path $root 'policy-a'; $policyB = Join-Path $root 'policy-b'
[void](New-Item -ItemType Directory -Path $policyA, $policyB)
$filesA = @(Export-PolicyCsv -Dir $policyA -Model $policyModel); $filesB = @(if ($policyBack) { Export-PolicyCsv -Dir $policyB -Model $policyBack })
$differs = @(Get-ChildItem -LiteralPath $policyA -File | Where-Object { -not (Test-Path -LiteralPath (Join-Path $policyB $_.Name)) -or [System.IO.File]::ReadAllText($_.FullName) -cne [System.IO.File]::ReadAllText((Join-Path $policyB $_.Name)) })
Assert-That ($filesA.Count -ge 5 -and $filesA.Count -eq $filesB.Count -and $differs.Count -eq 0) "The Data policies CSV files written from a restored model should equal those from the original (files $($filesA.Count) and $($filesB.Count); different: $($differs.Name -join ', '))."

# removal deletes only what a checkpoint is made of
$script:Checkpoint = @{ Dir = $cpDir }
'keep me' | Set-Content (Join-Path $cpDir 'notes.txt')
Clear-Checkpoint 6>$null
Assert-That ((Test-Path -LiteralPath $cpDir) -and @(Get-ChildItem -LiteralPath $cpDir -File).Count -eq 1 -and (Test-Path -LiteralPath (Join-Path $cpDir 'notes.txt'))) 'Removing a checkpoint should delete its files and keep any other file (and then the folder).'
Remove-Item (Join-Path $cpDir 'notes.txt'); Clear-Checkpoint 6>$null
Assert-That (-not (Test-Path -LiteralPath $cpDir)) 'An empty checkpoint folder should be removed with the checkpoint.'
$script:Checkpoint = $null

# ---- 4c. what the Estate, People and access and Spend and capacity pages keep in memory reads back exactly (the real collectors against a made-up network)
function Get-AccessTokenFor { param([string]$Resource) 'fake-token' }
function Start-Sleep { param([int]$Seconds, [int]$Milliseconds) }
function Invoke-WebRequest {
    [CmdletBinding()]
    param([string]$Uri, [string]$Method = 'GET', $Headers, [switch]$UseBasicParsing, $Body, $ContentType, [int]$TimeoutSec)
    $answer = @{ value = @() }
    if ($Uri -match 'licensing/tenantCapacity') {
        $answer = @{
            tenantId = '5d2f7a1c-3b84-4e6d-9a10-c47e8b2f6d35'; licenseModelType = 'StorageDriven'; capacitySummary = @{ status = 'AvailableByOverflow'; statusMessage = 'Log capacity is covered by database capacity.'; statusMessageCode = 'LogOverDBCover' }
            tenantCapacities = @(
                @{ capacityType = 'Database'; capacityUnits = 'MB'; totalCapacity = 1126400; consumption = @{ actual = 1262000 }; status = 'NotAvailable'; capacityEntitlements = @(@{ capacitySubType = 'DatabaseBase'; capacityType = 'Database'; totalCapacity = 10240 }) }
                @{ capacityType = 'File'; capacityUnits = 'MB'; totalCapacity = 4300800; consumption = @{ actual = 1228800 }; status = 'Available' }
            )
        }
    }
    elseif ($Uri -match 'licensing/billingPolicies\?') { $answer = @{ value = @(@{ id = 'b1111111-1111-4111-8111-000000000001'; name = 'Contoso PAYG'; status = 'Enabled'; location = 'unitedstates'; lastModifiedOn = '2026-11-20T10:00:00Z'; billingInstrument = @{ subscriptionId = 'a2222222-2222-4222-8222-000000000009'; resourceGroup = 'rg-copilot' } }) } }
    [pscustomobject]@{ StatusCode = 200; Content = ($answer | ConvertTo-Json -Depth 20 -Compress); Headers = $null }
}
Reset-ResultState
$prodEnv = [pscustomobject]@{ Id = 'E0000000-0000-4000-8000-000000000001'; Name = 'Contoso Production'; Type = 'Production' }
$sandEnv = [pscustomobject]@{ Id = 'e0000000-0000-4000-8000-000000000003'; Name = 'Contoso Sandbox'; Type = 'Sandbox' }
$script:EnvMap = @{ $prodEnv.Id = $prodEnv; $sandEnv.Id = $sandEnv }
Add-AccessRow '6.1' $prodEnv 'Alice Admin' 'alice@contoso.test' 'User' 'System Administrator' 'Direct'
Add-AccessRow '6.1' $prodEnv 'Bob Builder' 'bob@contoso.test' 'User' 'System Administrator' 'Via team' 'Platform admins'
Add-AccessRow '3.3' $sandEnv 'Carol Maker' 'carol@contoso.test' 'User' 'Environment Maker' 'Direct'
Add-AccessSource '6.1' -Read 2 -Total 2 -Partial 1
Add-AccessSource '3.3' -Read 1 -Total 2
Add-AccessEnvironment '6.1' $prodEnv
$script:OwnerInfo = @{ Ran = $true; Checked = @{ 'a1' = $true }; Apps = @{ 'sp1' = $true } }
$script:AppReach = [pscustomobject]@{ Rows = @([pscustomobject]@{ App = 'Contoso App'; Environment = 'Contoso Production'; Owner = 'Alice Admin'; SharedUsers = 12; SharedGroups = 1; PremiumConnectors = 2; CustomConnectors = 0; LastModified = '2026-11-01' }); Environments = 1 }
$script:EmptyInventory = $true; $script:InventoryRefused = 403
$script:UsageLastUsed = @{ 'a1' = '2026-12-01T00:00:00.0000000Z'; 'f2' = '2026-06-15T08:30:00.0000000Z' }
Test-Capacity 6>$null 3>$null
$peopleBefore = Get-PeopleModel
$capacityBefore = Get-SpendCapacityModel $script:Spend.Capacity
Assert-That ($null -ne $peopleBefore -and @($script:AccessRows).Count -eq 3 -and $null -ne $capacityBefore -and $script:Spend.Billing.Ok -and @($script:Spend.Billing.Data).Count -eq 1) 'The collectors of the People and access and Spend and capacity pages should have filled their state for the round trip.'
$pagesDir = Join-Path $root 'pages'
$CheckpointPath = $pagesDir; $ResumeFrom = $null
Initialize-CheckpointRun 6>$null
$script:Inventory = @{}
Save-Checkpoint '(inventory)'
Assert-That (-not $script:Checkpoint.Disabled) 'A checkpoint that holds the access rows, the owner lookup, the app reach and the spend data should be written.'
Reset-ResultState
$CheckpointPath = $null; $ResumeFrom = $pagesDir
Initialize-CheckpointRun 6>$null
Restore-Checkpoint 6>$null
$peopleAfter = Get-PeopleModel
$capacityAfter = Get-SpendCapacityModel $script:Spend.Capacity
$pageProblem = (Compare-Value $peopleBefore $peopleAfter 'People model'), (Compare-Value $capacityBefore $capacityAfter 'Spend capacity model') | Where-Object { $_ }
Assert-That (-not $pageProblem) "The People and access model and the Spend and capacity model built from a restored checkpoint should equal those built from the original state: $($pageProblem -join '; ')"
Assert-That ($script:OwnerInfo.Ran -and $script:OwnerInfo.Apps.ContainsKey('sp1') -and $script:OwnerInfo.Checked.ContainsKey('a1') -and $script:AppReach.Rows.Count -eq 1 -and $script:AppReach.Rows[0].SharedUsers -eq 12 -and $script:EmptyInventory -and $script:InventoryRefused -eq 403 -and $script:AccessEnvRead.ContainsKey('6.1|e0000000-0000-4000-8000-000000000001') -and $script:AccessSource['3.3'].Total -eq 2) 'The owner lookup, the app reach, the inventory flags and the access sources should be restored.'
Assert-That ($script:Spend.Billing.Ok -and @($script:Spend.Billing.Data).Count -eq 1 -and $script:Spend -is [System.Collections.Specialized.OrderedDictionary]) 'The spend data should be restored as the dictionary the steps keep, with the billing policies that were read.'
Assert-That ($script:UsageLastUsed -is [hashtable] -and $script:UsageLastUsed.Count -eq 2 -and $script:UsageLastUsed['a1'] -eq '2026-12-01T00:00:00.0000000Z' -and $script:UsageLastUsed['f2'] -like '2026-06-15*') 'The last use of each item (the usage records the orphan risk reads) should be restored as the dictionary the steps keep.'
$script:Checkpoint = $null
Remove-Item -LiteralPath 'Function:\Invoke-WebRequest', 'Function:\Get-AccessTokenFor', 'Function:\Start-Sleep' -ErrorAction SilentlyContinue
Reset-ResultState

# ---- 5. every script-scope variable a function writes is saved or is not a result
$notResults = @{
    Auth = 'the sign-in and its tokens are never saved'; Checklist = 'loaded again by every run'; ChecklistSource = 'set while the checklist loads'; Checkpoint = 'the checkpoint itself'; CheckpointBudget = 'the reader''s counter'
    ExceptionRows = 'read again from the exceptions file'; ExceptionsLoaded = 'read again from the exceptions file'; StepConfidence = 'reset by every step'; Redaction = 'built when the files are written'
    CoverageGaps = 'built by Write-Report'; DriftModel = 'built by Write-Report'; Executive = 'built by Write-Report'; ExtraReports = 'built by Write-Report'; OfficeFiles = 'built by Write-Report'; RunGate = 'built by Write-Report'
    Pdf = 'the browser that prints the PDF files, looked for again by every run, and the files it printed (built by Write-Report)'
    DocxLinks = 'kept while the Word report is written'; DocxState = 'kept while the Word report is written'; PptxDeck = 'kept while the deck is written'; PptxSlide = 'kept while the deck is written'
    StepCoverageNotes = 'per-step scratch, cleared by Invoke-Step before and after every step (the notes it held are in the findings)'; StepCoverage = 'per-step scratch, cleared by Invoke-Step before and after every step (the note it held is in the findings)'
    StepCoverageKeys = 'per-step scratch, cleared by Invoke-Step before and after every step'
    AccessLevelOf = 'a cache of what a role lets its holder do, filled again on demand'; PeopleModel = 'built by Write-Report from the saved access rows'
    EstateFiles = 'the files the report writers wrote'; BriefFiles = 'the files the report writers wrote'; RunOutcome = 'worked out at the end of the run from the saved results'
    OutputCreated = 'set from the output folder before the run starts'; RunCompleted = 'set when the run ends'; RedactionCheck = 'built when the files are written'
    RunTimer = 'the stopwatch of this run'; CurrentStep = 'the name of the running step, for the console'; StepIndex = 'console step numbering, set again from the plan by every run'
    StepTotal = 'console step numbering, set again from the plan by every run'; TokenFailureNoted = 'console: says once for each service that a token could not be got'; Ui = 'console style, set up when the script starts'
    GetPropPaths = 'a cache of the split path segments Get-Prop reads, filled again on demand'
}
$errorsOut = $null
$tree = [System.Management.Automation.Language.Parser]::ParseFile($ScriptPath, [ref]$null, [ref]$errorsOut)
function Get-ScriptVariableRoot {
    param($Expr)
    $cur = $Expr
    while ($cur) {
        if ($cur -is [System.Management.Automation.Language.VariableExpressionAst]) { if ($cur.VariablePath.IsScript) { return ($cur.VariablePath.UserPath -replace '^script:', '') } else { return $null } }
        if ($cur -is [System.Management.Automation.Language.IndexExpressionAst]) { $cur = $cur.Target; continue }
        if ($cur -is [System.Management.Automation.Language.MemberExpressionAst]) { $cur = $cur.Expression; continue }
        if ($cur -is [System.Management.Automation.Language.ConvertExpressionAst]) { $cur = $cur.Child; continue }
        return $null
    }
    return $null
}
$written = @{}
foreach ($n in $tree.FindAll({ param($x) $x -is [System.Management.Automation.Language.AssignmentStatementAst] -or $x -is [System.Management.Automation.Language.UnaryExpressionAst] -or $x -is [System.Management.Automation.Language.InvokeMemberExpressionAst] }, $true)) {
    $fn = $n.Parent
    while ($fn -and $fn -isnot [System.Management.Automation.Language.FunctionDefinitionAst]) { $fn = $fn.Parent }
    if (-not $fn) { continue }
    $var = $null
    if ($n -is [System.Management.Automation.Language.AssignmentStatementAst]) { $var = Get-ScriptVariableRoot $n.Left }
    elseif ($n -is [System.Management.Automation.Language.UnaryExpressionAst]) { if ($n.TokenKind -in 'PostfixPlusPlus', 'PostfixMinusMinus', 'PlusPlus', 'MinusMinus') { $var = Get-ScriptVariableRoot $n.Child } }
    elseif ($n.Member.Value -in 'Add', 'Clear', 'Remove', 'Insert', 'AddRange') { $var = Get-ScriptVariableRoot $n.Expression }
    if ($var) { $written[$var] = $fn.Name }
}
$saved = @($script:CheckpointAppend) + @($script:CheckpointState) + @('Inventory')
foreach ($v in $written.Keys) {
    Assert-That ($saved -contains $v -or $notResults.ContainsKey($v)) "The script-scope variable `$script:$v is written by $($written[$v]) but is neither saved by the checkpoint nor on the list of variables that are not results: add it to `$script:CheckpointState or `$script:CheckpointAppend (or to the list in this test with the reason)."
}
foreach ($v in $saved) { Assert-That ($written.ContainsKey($v) -or $v -eq 'Inventory') "The checkpoint saves `$script:$v, which no function writes any more: remove it from the lists." }
foreach ($v in $script:CheckpointState + $script:CheckpointAppend) { Assert-That ($null -ne (Get-Variable -Name $v -Scope Script -ErrorAction SilentlyContinue)) "The checkpoint saves `$script:$v, which does not exist." }

# ---- part 2: the real script, stopped part-way and resumed (separate processes, the end-to-end mock)
$mock = Join-Path $toolsDir 'EndToEndMock.ps1'
function Invoke-Run {
    param([string]$Name, [hashtable]$Arguments, [string]$KillAt = '', [string]$Tenant = '')
    $dir = Join-Path $script:root $Name
    $Arguments['OutputPath'] = $dir
    $env:PPCS_E2E_ARGS = ($Arguments | ConvertTo-Json -Compress); $env:PPCS_E2E_KILL_AT = $KillAt; $env:PPCS_E2E_TENANT = $Tenant; $env:PPCS_E2E_SCENARIO = 'standard'
    Remove-Item Env:\PPCS_DOTSOURCE -ErrorAction SilentlyContinue
    $psi = New-Object System.Diagnostics.ProcessStartInfo
    $psi.FileName = $hostExe
    $psi.Arguments = '-NoProfile -NonInteractive -Command ". ''' + $mock.Replace("'", "''") + '''; Invoke-E2ERun -Script ''' + $ScriptPath.Replace("'", "''") + '''"'
    $psi.UseShellExecute = $false; $psi.CreateNoWindow = $true; $psi.RedirectStandardOutput = $true; $psi.RedirectStandardError = $true
    $timer = [Diagnostics.Stopwatch]::StartNew()
    $proc = [System.Diagnostics.Process]::Start($psi)
    $stdout = $proc.StandardOutput.ReadToEndAsync(); $stderr = $proc.StandardError.ReadToEndAsync()
    $timedOut = -not $proc.WaitForExit(600000)
    if ($timedOut) { & taskkill.exe /PID $proc.Id /T /F 2>&1 | Out-Null } else { $proc.WaitForExit() }
    $text = $stdout.Result + $stderr.Result
    Write-Host ('  run {0}: exit {1} in {2:N0} s' -f $Name, $(if ($timedOut) { -1 } else { $proc.ExitCode }), $timer.Elapsed.TotalSeconds)
    $calls = [regex]::Match($text, 'E2E CALLS: (\d+)').Groups[1].Value
    [pscustomobject]@{ Name = $Name; Dir = $dir; Code = $(if ($timedOut) { -1 } else { $proc.ExitCode }); Text = $text; Calls = $(if ($calls) { [int]$calls } else { -1 }) }
}
function Read-Findings { param([string]$Dir) @(Import-Csv -LiteralPath (Join-Path $Dir 'findings.csv')) }
function Get-FindingKey { param($Rows) (@($Rows | ForEach-Object { '{0}|{1}|{2}|{3}' -f $_.Id, $_.Title, $_.Status, $_.Severity } | Sort-Object)) -join "`n" }

try {
    $common = @{ Format = @('Html'); SkipDrift = $true }
    $plain = Invoke-Run 'plain' ($common.Clone())
    Assert-That ($plain.Code -eq 0 -and $plain.Calls -gt 80) "A run without the new parameters should finish (exit $($plain.Code), $($plain.Calls) calls)."
    Assert-That ($plain.Text -cnotmatch 'Checkpoint|Skipping:|Resuming') "A run without the new parameters should say nothing about checkpoints (found: $([regex]::Match($plain.Text, '(?m)^.*(Checkpoint|Skipping:|Resuming).*$').Value))"

    $cpRun = Join-Path $root 'cp-run'
    $arguments = $common.Clone(); $arguments.CheckpointPath = $cpRun
    $stopped = Invoke-Run 'stopped' $arguments '60'
    Assert-That ($stopped.Code -eq 137) "The run that is stopped part-way should end abruptly (exit $($stopped.Code))."
    $stoppedManifest = $null
    try { $stoppedManifest = Read-CheckpointManifest $cpRun } catch { Assert-That $false "A run that is stopped part-way should leave a valid checkpoint: $($_.Exception.Message)" }
    Assert-That ($stoppedManifest -and @($stoppedManifest.Steps).Count -ge 8 -and @($stoppedManifest.Steps).Count -lt 25 -and @(Get-ChildItem -LiteralPath $cpRun -Filter '*.tmp').Count -eq 0) "The checkpoint of a stopped run should hold the steps that were done and no temporary file ($(@($stoppedManifest.Steps).Count) steps)."
    Assert-That (-not (Test-Path -LiteralPath (Join-Path $stopped.Dir 'report.html'))) 'The stopped run should not have written a report.'

    # a checkpoint that does not match is refused before any work is done
    $refusals = @(
        @{ Name = 'redact'; Extra = @{ Redact = $true }; Tenant = ''; Pattern = 'without -Redact' }
        @{ Name = 'tenant'; Extra = @{}; Tenant = 'other'; Pattern = 'another tenant' }
        @{ Name = 'scope'; Extra = @{ StaleDays = 100 }; Tenant = ''; Pattern = 'scope or limit parameters' }
        @{ Name = 'both'; Extra = @{ CheckpointPath = (Join-Path $root 'elsewhere') }; Tenant = ''; Pattern = 'its own folder' }
    )
    foreach ($r in $refusals) {
        $a = $common.Clone(); $a.ResumeFrom = $cpRun; foreach ($k in $r.Extra.Keys) { $a[$k] = $r.Extra[$k] }
        $run = Invoke-Run "refused-$($r.Name)" $a '' $r.Tenant
        Assert-That ($run.Code -ne 0 -and $run.Text -match $r.Pattern -and -not (Test-Path -LiteralPath (Join-Path $run.Dir 'report.html'))) "Resuming with a different $($r.Name) should be refused with a clear message (exit $($run.Code))."
    }
    $a = $common.Clone(); $a.CheckpointPath = (Join-Path $root 'inside-output\checkpoint')
    $insideRun = Invoke-Run 'inside-output' $a
    Assert-That ($insideRun.Code -ne 0 -and $insideRun.Text -match 'inside the output folder' -and -not (Test-Path -LiteralPath (Join-Path $root 'inside-output\checkpoint'))) "A checkpoint folder inside the output folder should be refused before anything is written (exit $($insideRun.Code))."
    $resumeArgs = $common.Clone(); $resumeArgs.ResumeFrom = $cpRun
    $resumed = Invoke-Run 'resumed' $resumeArgs
    Assert-That ($resumed.Code -eq 0) "The resumed run should finish (exit $($resumed.Code)). Console: $($resumed.Text.Substring(0, [Math]::Min(1200, $resumed.Text.Length)))"
    Assert-That ($resumed.Text -match 'Resuming from the checkpoint saved at \d{4}-\d{2}-\d{2} \d{2}:\d{2} UTC: \d+ step\(s\) are done and will be skipped' -and @([regex]::Matches($resumed.Text, '(?m)^\s*Skipping: ')).Count -ge 8) 'The resumed run should say it resumes and list the steps it skips.'
    Assert-That ($resumed.Calls -gt 0 -and $resumed.Calls -lt $plain.Calls) "The resumed run should make fewer API calls than a full run ($($resumed.Calls) against $($plain.Calls))."
    Assert-That (-not (Test-Path -LiteralPath $cpRun) -and $resumed.Text -match 'Checkpoint deleted') 'The checkpoint should be deleted when the resumed run has written its reports.'
    $plainRows = Read-Findings $plain.Dir; $resumedRows = Read-Findings $resumed.Dir
    Assert-That ($plainRows.Count -eq $resumedRows.Count -and (Get-FindingKey $plainRows) -ceq (Get-FindingKey $resumedRows)) 'The resumed run should write the same findings (ID, title, status, severity) as the uninterrupted run.'
    $plainSummary = Get-Content -LiteralPath (Join-Path $plain.Dir 'run-summary.json') -Raw | ConvertFrom-Json
    $resumedSummary = Get-Content -LiteralPath (Join-Path $resumed.Dir 'run-summary.json') -Raw | ConvertFrom-Json
    Assert-That ($plainSummary.Scores.Overall -eq $resumedSummary.Scores.Overall -and (($plainSummary.Counts | ConvertTo-Json -Compress) -ceq ($resumedSummary.Counts | ConvertTo-Json -Compress)) -and (($plainSummary.Kpis | ConvertTo-Json -Compress) -ceq ($resumedSummary.Kpis | ConvertTo-Json -Compress))) 'The score, the counts and the KPIs of the resumed run should equal those of the uninterrupted run.'
    Assert-That ($resumedSummary.Api.Total -eq $plainSummary.Api.Total -and $resumedSummary.Api.Expected -eq $plainSummary.Api.Expected) 'The API calls of the steps that were skipped should still be in the API log.'
    $extraLimitation = @($resumedSummary.Limitations | Where-Object { $_.Area -eq 'Resumed run' })
    Assert-That ($extraLimitation.Count -eq 1 -and @($plainSummary.Limitations | Where-Object { $_.Area -eq 'Resumed run' }).Count -eq 0 -and (@($resumedSummary.Limitations).Count - 1) -eq @($plainSummary.Limitations).Count) 'Only the resumed run should carry the Resumed run limitation, and no other limitation should be added or lost.'
    $evidencePlain = @(Get-ChildItem -LiteralPath (Join-Path $plain.Dir 'evidence') -Filter '*.csv' | ForEach-Object { $_.Name } | Sort-Object)
    $evidenceResumed = @(Get-ChildItem -LiteralPath (Join-Path $resumed.Dir 'evidence') -Filter '*.csv' | ForEach-Object { $_.Name } | Sort-Object)
    Assert-That (($evidencePlain -join '|') -ceq ($evidenceResumed -join '|')) 'The resumed run should write the same evidence files.'
    # The rows of some evidence tables come out in the order of a hashtable, which differs between any two processes, so the rows are compared as a set.
    $sameEvidence = @($evidencePlain | Where-Object { ((@(Get-Content -LiteralPath (Join-Path $plain.Dir "evidence\$_")) | Sort-Object) -join "`n") -cne ((@(Get-Content -LiteralPath (Join-Path $resumed.Dir "evidence\$_")) | Sort-Object) -join "`n") })
    Assert-That ($sameEvidence.Count -eq 0) "The evidence files of the resumed run should hold the same rows as those of the uninterrupted run (different: $($sameEvidence -join ', '))."
    # The Data policies page reads two more lists after check 4.1. It is its own checkpoint unit, so the resumed run neither repeats those calls nor loses the page and its files.
    $pageCalls = { param($Dir) @(Import-Csv -LiteralPath (Join-Path $Dir 'api-log.csv') | Where-Object { $_.Name -like 'Governance: advanced connector polic*' }).Count }
    Assert-That ((& $pageCalls $plain.Dir) -ge 1 -and (& $pageCalls $resumed.Dir) -eq (& $pageCalls $plain.Dir)) "The calls of the Data policies page should be made once in a resumed run, as in an uninterrupted one ($(& $pageCalls $resumed.Dir) against $(& $pageCalls $plain.Dir))."
    $filesPlain = @(Get-ChildItem -LiteralPath $plain.Dir -File | ForEach-Object { $_.Name } | Sort-Object)
    $filesResumed = @(Get-ChildItem -LiteralPath $resumed.Dir -File | ForEach-Object { $_.Name } | Sort-Object)
    Assert-That (($filesPlain -join '|') -ceq ($filesResumed -join '|')) "The resumed run should write the same files, the Data policies files included (only in one: $((Compare-Object $filesPlain $filesResumed | ForEach-Object { $_.InputObject }) -join ', '))."
    $policyFiles = @($filesPlain | Where-Object { $_ -like 'data-polic*' -or $_ -like 'environment-effective-policies*' })
    Assert-That ($policyFiles.Count -ge 1) 'The uninterrupted run on the mock tenant should write the Data policies files.'
    $samePolicy = @($policyFiles | Where-Object { -not (Test-Path -LiteralPath (Join-Path $resumed.Dir $_)) -or ((@(Get-Content -LiteralPath (Join-Path $plain.Dir $_)) | Sort-Object) -join "`n") -cne ((@(Get-Content -LiteralPath (Join-Path $resumed.Dir $_)) | Sort-Object) -join "`n") })
    Assert-That ($samePolicy.Count -eq 0) "The Data policies files of the resumed run should hold the same rows as those of the uninterrupted run (different: $($samePolicy -join ', '))."
    $pagePlain = [System.IO.File]::ReadAllText((Join-Path $plain.Dir 'report.html')) -match "id='policies'"
    $pageResumed = [System.IO.File]::ReadAllText((Join-Path $resumed.Dir 'report.html')) -match "id='policies'"
    Assert-That ($pagePlain -and $pageResumed) "The Data policies page should be in the report of the uninterrupted run and of the resumed run (found $pagePlain and $pageResumed)."
    $coveragePlain = ($plainSummary.Coverage | ConvertTo-Json -Compress -Depth 5); $coverageResumed = ($resumedSummary.Coverage | ConvertTo-Json -Compress -Depth 5)
    Assert-That ($coveragePlain -ceq $coverageResumed -and @($plainSummary.Coverage).Count -ge 1) "The scan coverage records of the resumed run should equal those of the uninterrupted run (run-summary.json Coverage)."
    # The Estate, People and access and Spend and capacity pages and the Summary are built from what the steps kept in memory, so their data files, the sections of the report and the
    # outcome of the run show whether the checkpoint kept all of it. The rows are compared as a set: a hashtable comes out in a different order in every process.
    $dataFiles = @($filesPlain | Where-Object { $_ -like '*.csv' -and $_ -ne 'api-log.csv' })
    $differentData = @($dataFiles | Where-Object { -not (Test-Path -LiteralPath (Join-Path $resumed.Dir $_)) -or ((@(Get-Content -LiteralPath (Join-Path $plain.Dir $_)) | Sort-Object) -join "`n") -cne ((@(Get-Content -LiteralPath (Join-Path $resumed.Dir $_)) | Sort-Object) -join "`n") })
    Assert-That ($dataFiles.Count -ge 15 -and $differentData.Count -eq 0) "Every data file of the resumed run should hold the same rows as the uninterrupted run (different: $($differentData -join ', '); $($dataFiles.Count) files compared)."
    $newPageFiles = @('makers.csv', 'asset-register.csv', 'connector-usage.csv', 'important-dates.csv', 'decisions.csv')
    Assert-That (@($newPageFiles | Where-Object { $filesPlain -contains $_ }).Count -eq 5) 'The uninterrupted run on the mock tenant should write the files of the Estate page and the Summary, so the comparison above covers them (the People and access and Spend and capacity state is checked in part 1).'
    $sectionsOf = { param($Dir) (@([regex]::Matches([System.IO.File]::ReadAllText((Join-Path $Dir 'report.html')), "<section class='panel' id='([A-Za-z0-9_-]+)'") | ForEach-Object { $_.Groups[1].Value }) -join '|') }
    Assert-That ((& $sectionsOf $plain.Dir) -ceq (& $sectionsOf $resumed.Dir) -and (& $sectionsOf $plain.Dir) -match 'estate' -and (& $sectionsOf $plain.Dir) -match 'people') "The report of the resumed run should have the same sections as the uninterrupted run, the Estate and People and access pages included ($(& $sectionsOf $plain.Dir) against $(& $sectionsOf $resumed.Dir))."
    Assert-That ((($plainSummary.Outcome | ConvertTo-Json -Compress -Depth 5) -ceq ($resumedSummary.Outcome | ConvertTo-Json -Compress -Depth 5)) -and $null -ne $plainSummary.Outcome) 'The outcome of the resumed run (run-summary.json Outcome) should equal that of the uninterrupted run.'
}
finally { Remove-Item -LiteralPath $root -Recurse -Force -ErrorAction SilentlyContinue }

if ($failures.Count -gt 0) {
    $failures | ForEach-Object { Write-Output "FAIL: $_" }
    throw "$($failures.Count) of $checks checkpoint checks failed."
}
# The child processes above leave their exit code in $LASTEXITCODE. A CI step runs this file inside a wrapper that exits with that variable when it is set, which would fail a passing test.
$global:LASTEXITCODE = 0
Write-Output "PASS: $checks checkpoint checks."
