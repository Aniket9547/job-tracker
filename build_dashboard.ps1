# Rebuilds dashboard_page.dat (shown at http://localhost:8790/) from job_tracker.csv. Never changes the CSV.
$ErrorActionPreference = 'Stop'
$dir = $PSScriptRoot
if (-not (Test-Path (Join-Path $dir 'job_tracker.csv'))) { Copy-Item (Join-Path $dir 'sample_jobs.csv') (Join-Path $dir 'job_tracker.csv') }   # first run: start with sample data
$rows = @(Import-Csv (Join-Path $dir 'job_tracker.csv') -Encoding UTF8)
if ($rows.Count -eq 0) { throw 'job_tracker.csv has no rows; dashboard left unchanged.' }
$need = 'Company','Role','Location','Posted Date','Match Score','Application URL','Recruiter Profile','Application Status','Follow-up Date'
$missing = $need | Where-Object { $rows[0].PSObject.Properties.Name -notcontains $_ }
if ($missing) { throw "Missing columns: $($missing -join ', '); dashboard left unchanged." }
$data = @($rows | ForEach-Object {
    [pscustomobject]@{
        company = "$($_.Company)"; role = "$($_.Role)"; location = "$($_.Location)"
        posted = "$($_.'Posted Date')"; score = "$($_.'Match Score')"; url = "$($_.'Application URL')"
        recruiter = "$($_.'Recruiter Profile')"; status = "$($_.'Application Status')"; follow = "$($_.'Follow-up Date')"
    }
})
$json = (ConvertTo-Json -InputObject $data -Compress).Replace('<', '\u003c')
$stamp = (Get-Date).ToString('d MMMM yyyy, h:mm tt', [Globalization.CultureInfo]::InvariantCulture)
$html = [IO.File]::ReadAllText((Join-Path $dir 'dashboard_template.txt'), [Text.Encoding]::UTF8)
$kwPath = Join-Path $dir 'keywords.txt'
$kw = @(if (Test-Path $kwPath) { [IO.File]::ReadAllLines($kwPath) | Where-Object { $_.Trim() } })
$kwJson = (ConvertTo-Json -InputObject $kw -Compress).Replace('<', '\u003c')
$html = $html.Replace('__KEYWORDS__', $kwJson).Replace('__UPDATED__', $stamp).Replace('__DATA__', $json)
[IO.File]::WriteAllText((Join-Path $dir 'dashboard_page.dat'), $html, (New-Object Text.UTF8Encoding($false)))
"Dashboard rebuilt: $($rows.Count) jobs"
