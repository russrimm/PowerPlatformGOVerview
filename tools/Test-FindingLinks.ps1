<#
.SYNOPSIS
    Checks finding-link copy feedback and fragment fallback without a tenant.
.DESCRIPTION
    Runs the real report JavaScript in Node's built-in VM with a small DOM fixture.
    Covers clipboard success, rejection, synchronous throw, missing API/method,
    same-fragment fallback, cross-page routing and subsequent topic navigation.
    Node.js must already be installed; no packages or network access are used.
.PARAMETER KeepReportPath
    Keeps a two-script, CSP-protected HTML fixture for browser verification.
#>
#requires -Version 7.0
[CmdletBinding()]
param([string]$ScriptPath, [string]$KeepReportPath)

$ErrorActionPreference = 'Stop'
$toolsDir = if ($PSScriptRoot) { $PSScriptRoot } else { Split-Path -Parent $MyInvocation.MyCommand.Path }
if (-not $ScriptPath) { $ScriptPath = Join-Path (Split-Path -Parent $toolsDir) 'Invoke-PPCSReview.ps1' }
$node = Get-Command node -ErrorAction Stop
$env:PPCS_DOTSOURCE = '1'
. $ScriptPath

$root = Join-Path ([IO.Path]::GetTempPath()) ('ppcs-finding-links-' + [guid]::NewGuid().ToString('N'))
[void](New-Item -ItemType Directory -Path $root)
try {
    $js = Get-ReportJs
    if ($KeepReportPath) {
        [void](New-Item -ItemType Directory -Force -Path $KeepReportPath)
        $html = @"
<!doctype html><html><head><meta charset="utf-8">$(Get-CspMeta)<title>Finding links</title>
<style>html.js .rpage{display:none}html.js .rpage.on{display:block}</style>
<script>$script:JsMarker</script></head><body>
<nav class="top"><a href="#summary">Summary</a> <a href="#findings">All findings</a> <a href="#manual">Manual</a></nav>
<main><div id="pageStatus" role="status" aria-live="polite"></div>
<div class="rpage" data-page="summary"><section id="summary"><h2>Summary</h2><a class="perma" href="#finding-1">#</a></section></div>
<div class="rpage" data-page="findings"><section id="findings"><h2>All findings</h2>
<details class="area"><summary>Findings</summary><article class="finding" id="finding-1">Test finding <a class="perma" href="#finding-1">#</a></article></details></section></div>
<div class="rpage" data-page="manual"><section id="manual"><h2>Manual</h2></section></div>
</main><script>$js</script></body></html>
"@
        [IO.File]::WriteAllText((Join-Path $KeepReportPath 'finding-links.html'), $html, (New-Object Text.UTF8Encoding($false)))
    }
    $harness = @'
const assert = require('node:assert/strict');
const vm = require('node:vm');
let checks = 0;
function eq(actual, expected, message) { assert.equal(actual, expected, message); checks++; }
async function test(mode, initialHash = '', paged = true) {
    const handlers = {}, timers = [], copies = [];
    function element(attrs = {}, parent = null) {
        const classes = new Set((attrs.class || '').split(' '));
        return {
            attrs, parentElement: parent, textContent: attrs.text || '', hidden: false, open: false,
            style: {}, offsetHeight: 0, offsetTop: 0,
            classList: {
                contains: c => classes.has(c), add: c => classes.add(c), remove: c => classes.delete(c),
                toggle(c, value) { const on = value === undefined ? !classes.has(c) : value; on ? classes.add(c) : classes.delete(c); return on; }
            },
            getAttribute(k) { return attrs[k] === undefined ? null : attrs[k]; },
            setAttribute(k, v) { attrs[k] = v; }, removeAttribute(k) { delete attrs[k]; },
            hasAttribute(k) { return attrs[k] !== undefined; },
            addEventListener(k, fn) { this[k] = fn; },
            closest(s) {
                if ((s === '.rpage' && classes.has('rpage')) || (s === 'details' && attrs.details) ||
                    (s === 'nav.top' && attrs.nav) || (s === 'a[href^="#"]' && attrs.href)) return this;
                return parent ? parent.closest(s) : null;
            },
            scrollIntoView() { this.scrolled = true; }, focus() { this.focused = true; },
            querySelector() { return null; }, querySelectorAll() { return []; }
        };
    }
    const live = element(), nav = element({nav: true});
    const pages = ['summary', 'findings', 'manual'].map(id => element({class: 'rpage', 'data-page': id}));
    const sections = pages.map(p => element({id: p.attrs['data-page']}, p));
    const links = sections.map(s => element({href: '#' + s.attrs.id, text: s.attrs.id}, nav));
    const details = element({details: true}, sections[1]);
    const finding = element({class: 'finding', id: 'finding-1'}, details);
    const anchor = element({href: '#finding-1', text: '#'}, sections[0]);
    const ids = Object.fromEntries(sections.map(s => [s.attrs.id, s])); ids['finding-1'] = finding;
    const document = {
        title: 'Report', documentElement: element(),
        getElementById: id => ids[id] || null, addEventListener(k, fn) { handlers['document-' + k] = fn; },
        querySelector: s => s === '#pageStatus' ? live : s === 'nav.top' ? nav : null,
        querySelectorAll(s) {
            return s === 'nav.top a[href^="#"]' ? links : s === '.rpage' ? (paged ? pages : []) :
                s === 'a.perma' ? [anchor] : s === '.finding' ? [finding] : [];
        }
    };
    let hash = initialHash, queued = false;
    const location = {
        get href() { return 'https://example.test/report.html' + hash; },
        get hash() { return hash; },
        set hash(value) { if (value !== hash) { hash = value; queued = true; } }
    };
    const navigator = {};
    if (mode !== 'absent') navigator.clipboard = mode === 'missing-method' ? {} : {
        writeText(url) {
            copies.push(url);
            if (mode === 'throw') throw new Error('Clipboard unavailable');
            return mode === 'denied' ? Promise.reject(new Error('Denied')) : Promise.resolve();
        }
    };
    const context = {
        document, location, navigator, history: {}, Date, getComputedStyle: () => ({position: 'static'}),
        setTimeout: fn => timers.push(fn),
        window: {scrollY: 0, addEventListener(k, fn) { handlers[k] = fn; }}
    };
    vm.runInNewContext(reportJs, context);
    // The capture listener runs before the permalink handler, as in a browser.
    handlers['document-click']({target: anchor});
    let prevented = false;
    anchor.click({preventDefault() { prevented = true; }});
    if (!prevented) location.hash = anchor.getAttribute('href');
    await Promise.resolve(); await Promise.resolve();
    if (queued) { queued = false; handlers.hashchange(); }
    const success = mode === 'success', native = mode === 'absent' || mode === 'missing-method';
    eq(prevented, !native, mode + ': native default');
    eq(copies.length, native ? 0 : 1, mode + ': clipboard calls');
    eq(hash, success ? initialHash : '#finding-1', mode + ': fragment');
    eq(anchor.textContent, success ? '\u2713' : '#', mode + ': feedback');
    if (success) {
        eq(copies[0], 'https://example.test/report.html#finding-1', 'copied absolute permalink');
        timers.forEach(fn => fn());
        eq(anchor.textContent, '#', 'success feedback resets');
    } else {
        eq(details.open, true, mode + ': finding revealed');
        eq(finding.scrolled, true, mode + ': finding scrolled into view');
        if (paged) eq(pages[1].classList.contains('on'), true, mode + ': finding page active');
        if (!native) eq(live.textContent.includes('Link copy unavailable.'), true, mode + ': readable failure after hashchange');
        else eq(live.textContent.includes('unavailable'), false, mode + ': native routing unchanged');
    }
    location.hash = '#manual'; handlers.hashchange();
    if (paged) {
        eq(pages[2].classList.contains('on'), true, mode + ': later navigation');
        eq(live.textContent, 'manual, topic 3 of 3', mode + ': later topic announcement');
    }
}
(async () => {
    for (const mode of ['success', 'denied', 'throw', 'absent', 'missing-method']) await test(mode);
    await test('denied', '#finding-1');
    await test('throw', '#finding-1');
    await test('denied', '', false);
    console.log(`Finding links: ${checks} assertions passed.`);
})().catch(error => { console.error(error); process.exitCode = 1; });
'@
    $file = Join-Path $root 'finding-links.js'
    $source = 'const reportJs = ' + (ConvertTo-Json -InputObject $js -Compress) + ";`r`n" + $harness
    [IO.File]::WriteAllText($file, $source, (New-Object Text.UTF8Encoding($false)))
    & $node.Source $file
    if ($LASTEXITCODE -ne 0) { throw 'Finding-link regression checks failed.' }
}
finally { Remove-Item -LiteralPath $root -Recurse -Force }
