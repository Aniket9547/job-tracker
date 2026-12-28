# Shows the dashboard at http://localhost:8790/ and runs check_jobs.ps1 when its button is clicked.
# Only this computer can reach it. It runs until Windows is shut down.
param([switch]$NoBrowser, [int]$Port = 8790)
$ErrorActionPreference = 'Stop'
$dir = $PSScriptRoot
if (-not (Test-Path (Join-Path $dir 'dashboard_page.dat'))) { [void](& (Join-Path $dir 'build_dashboard.ps1')) }
$home_ = "http://localhost:$Port/"
$l = New-Object Net.HttpListener
$l.Prefixes.Add($home_)
try { $l.Start() } catch { if (-not $NoBrowser) { Start-Process $home_ }; exit }   # already running
if (-not $NoBrowser) { Start-Process $home_ }

function Send-Text($c, [int]$code, [string]$type, [string]$text) {
    $b = [Text.Encoding]::UTF8.GetBytes($text)
    $c.Response.StatusCode = $code; $c.Response.ContentType = "$type; charset=utf-8"
    $c.Response.Headers['Cache-Control'] = 'no-store'
    $c.Response.ContentLength64 = $b.Length
    $c.Response.OutputStream.Write($b, 0, $b.Length); $c.Response.Close()
}
$tokenFile = Join-Path $dir 'apify_token.dat'   # encrypted: only this Windows user on this computer can read it
[Net.ServicePointManager]::SecurityProtocol = [Net.ServicePointManager]::SecurityProtocol -bor [Net.SecurityProtocolType]::Tls12
function Get-Apify([string]$path, [string]$token) {
    Invoke-RestMethod "https://api.apify.com/v2/$path" -Headers @{ Authorization = "Bearer $token" } -TimeoutSec 20
}
function Get-TokenInfo {
    if (-not (Test-Path $tokenFile)) { return @{ ok = $true; saved = $false } }
    $o = @{ ok = $true; saved = $true }
    try {
        $sec = (Get-Content $tokenFile -Raw).Trim() | ConvertTo-SecureString
        $d = (Get-Apify 'users/me/limits' (New-Object Net.NetworkCredential('', $sec)).Password).data
        $o.used = [Math]::Round([double]$d.current.monthlyUsageUsd, 2); $o.max = [double]$d.limits.maxMonthlyUsageUsd
        $o.reset = ([datetimeoffset]::Parse("$($d.monthlyUsageCycle.endAt)", [Globalization.CultureInfo]::InvariantCulture)).ToLocalTime().ToString('yyyy-MM-dd')
    } catch { if ($_.Exception.Response -and [int]$_.Exception.Response.StatusCode -eq 401) { $o.bad = $true } }
    $o
}
function Save-Token([string]$t) {
    $t = $t.Trim()
    if ($t -notmatch '^apify_api_[A-Za-z0-9]{20,}$') { return @{ ok = $false; error = 'This is not an Apify API token. It starts with apify_api_' } }
    try { [void](Get-Apify 'users/me' $t) } catch {
        if ($_.Exception.Response -and [int]$_.Exception.Response.StatusCode -eq 401) { return @{ ok = $false; error = 'Apify did not accept this token. Copy it again. Nothing was changed.' } }
        return @{ ok = $false; error = 'Apify could not be reached. Check the internet and try again. Nothing was changed.' }
    }
    ConvertTo-SecureString $t -AsPlainText -Force | ConvertFrom-SecureString | Set-Content $tokenFile -Encoding ASCII
    Get-TokenInfo
}
$kwFile = Join-Path $dir 'keywords.txt'   # the user's own search keywords, one per line
function Set-Keywords($list) {
    $k = @($list | ForEach-Object { ("$_" -replace '[^\p{L}\p{N} +#./&-]', ' ' -replace '\s+', ' ').Trim() } | Where-Object { $_.Length -ge 2 -and $_.Length -le 40 } | Select-Object -Unique)
    if ($k.Count -gt 12) { return @{ ok = $false; error = 'You can keep up to 12 keywords. Remove one first.' } }
    [IO.File]::WriteAllLines($kwFile, [string[]]$k, (New-Object Text.UTF8Encoding($false)))
    [void](& (Join-Path $dir 'build_dashboard.ps1'))
    @{ ok = $true; keywords = $k }
}
function Set-JobStatus([string]$url, [string]$status, [string]$oldDate) {
    if ($status -notin 'Applied', 'Not applied') { return @{ ok = $false; error = 'Unknown status.' } }
    $csv = Join-Path $dir 'job_tracker.csv'
    $rows = @(Import-Csv $csv -Encoding UTF8)
    $hit = @($rows | Where-Object { $_.'Application URL' -eq $url })
    if ($hit.Count -ne 1) { return @{ ok = $false; error = 'This job was not found in job_tracker.csv. Refresh the page.' } }
    $hit[0].'Application Status' = $status
    if ($status -eq 'Applied') { $hit[0].'Follow-up Date' = (Get-Date).AddDays(7).ToString('yyyy-MM-dd') }
    elseif ($oldDate -match '^\d{4}-\d\d-\d\d$') { $hit[0].'Follow-up Date' = $oldDate }
    try {
        $bom = [IO.File]::ReadAllBytes($csv)[0] -eq 0xEF
        [IO.File]::WriteAllText($csv, (($rows | ConvertTo-Csv -NoTypeInformation) -join "`r`n") + "`r`n", (New-Object Text.UTF8Encoding($bom)))
    } catch { return @{ ok = $false; error = 'job_tracker.csv could not be saved. If it is open in Excel, close it and try again.' } }
    [void](& (Join-Path $dir 'build_dashboard.ps1'))
    @{ ok = $true; follow = $hit[0].'Follow-up Date' }
}
try {
    while ($true) {
        $wait = $l.BeginGetContext($null, $null)
        [void]$wait.AsyncWaitHandle.WaitOne()
        $c = $l.EndGetContext($wait)
        try {
            $path = $c.Request.Url.AbsolutePath
            if ($c.Request.HttpMethod -eq 'GET' -and $path -eq '/') {
                Send-Text $c 200 'text/html' ([IO.File]::ReadAllText((Join-Path $dir 'dashboard_page.dat')))
            } elseif ($c.Request.HttpMethod -eq 'POST' -and $path -eq '/check' -and $c.Request.Headers['X-Job-Tracker'] -eq '1') {
                # The custom header stops other websites from starting a check.
                $out = & powershell -NoProfile -ExecutionPolicy Bypass -File (Join-Path $dir 'check_jobs.ps1') | Where-Object { "$_".StartsWith('{') } | Select-Object -Last 1
                if (-not $out) { $out = '{"ok":false,"error":"The check stopped unexpectedly. Run check_jobs.ps1 in PowerShell to see why."}' }
                Send-Text $c 200 'application/json' $out
            } elseif ($c.Request.HttpMethod -eq 'POST' -and $path -eq '/status' -and $c.Request.Headers['X-Job-Tracker'] -eq '1') {
                $rd = New-Object IO.StreamReader($c.Request.InputStream, [Text.Encoding]::UTF8)
                $q = $rd.ReadToEnd() | ConvertFrom-Json
                Send-Text $c 200 'application/json' (ConvertTo-Json (Set-JobStatus "$($q.url)" "$($q.status)" "$($q.follow)") -Compress)
            } elseif ($path -eq '/token' -and $c.Request.Headers['X-Job-Tracker'] -eq '1') {
                if ($c.Request.HttpMethod -eq 'POST') {
                    $rd = New-Object IO.StreamReader($c.Request.InputStream, [Text.Encoding]::UTF8)
                    $a = Save-Token "$(($rd.ReadToEnd() | ConvertFrom-Json).token)"
                } else { $a = Get-TokenInfo }
                Send-Text $c 200 'application/json' (ConvertTo-Json $a -Compress)
            } elseif ($c.Request.HttpMethod -eq 'POST' -and $path -eq '/keywords' -and $c.Request.Headers['X-Job-Tracker'] -eq '1') {
                $rd = New-Object IO.StreamReader($c.Request.InputStream, [Text.Encoding]::UTF8)
                Send-Text $c 200 'application/json' (ConvertTo-Json (Set-Keywords ($rd.ReadToEnd() | ConvertFrom-Json).keywords) -Compress)
            } else { Send-Text $c 404 'text/plain' 'Not found' }
        } catch { try { $c.Response.Abort() } catch {} }
    }
} finally { $l.Stop() }
