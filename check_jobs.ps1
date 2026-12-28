# Finds new jobs through Apify, filters them with fixed rules, adds them to job_tracker.csv
# and rebuilds the dashboard. Prints one JSON line with the result.
# -TestDir reads saved results (linkedin*.json, indeed*.json, naukri*.json) instead of calling Apify.
# -DryRun shows what would be added without writing anything.
param([string]$TestDir, [switch]$DryRun)
$ErrorActionPreference = 'Stop'
$dir = $PSScriptRoot
$csvPath = Join-Path $dir 'job_tracker.csv'
[Net.ServicePointManager]::SecurityProtocol = [Net.ServicePointManager]::SecurityProtocol -bor [Net.SecurityProtocolType]::Tls12

function Write-Result($o) { ConvertTo-Json -InputObject ([pscustomobject]$o) -Compress -Depth 5 }
function Get-Val($o, [string]$path) {
    if ($o.PSObject.Properties[$path]) { return $o.$path }
    foreach ($p in $path.Split('.')) { if ($null -eq $o) { return $null }; $o = $o.$p }
    $o
}
function Get-Day($v) {
    try { [datetimeoffset]::Parse("$v", [Globalization.CultureInfo]::InvariantCulture).ToLocalTime().ToString('yyyy-MM-dd') }
    catch { (Get-Date).ToString('yyyy-MM-dd') }
}
function Get-Clean($v) { (("$v" -replace '\s+', ' ').Trim()) -replace '^[=+\-@\s]+', '' }

# ---------- searches ----------
$titleExclude = 'senior','sr','manager','lead','sales','principal','head','architect'
$kwPath = Join-Path $dir 'keywords.txt'
$own = @(if (Test-Path $kwPath) { [IO.File]::ReadAllLines($kwPath) | ForEach-Object { $_.Trim() } | Where-Object { $_ } })
$ownOr = ($own | ForEach-Object { ' OR "' + $_ + '"' }) -join ''
$li = 'valig~linkedin-jobs-scraper'
$searches = @(
    @{ name = 'LinkedIn Kolkata'; kind = 'linkedin'; actor = $li; cap = 0.015; body = @{ location = 'Kolkata, West Bengal, India'; datePosted = 'r86400'; limit = 30; titleExclude = $titleExclude
        keywords = '"data analyst" OR "data associate" OR MIS OR reporting OR annotation OR "technical support" OR "application support" OR "service desk" OR tester' + $ownOr } }
    @{ name = 'LinkedIn remote'; kind = 'linkedin'; actor = $li; cap = 0.02; body = @{ location = 'India'; datePosted = 'r86400'; limit = 40; titleExclude = $titleExclude
        urlParam = @(@{ key = 'f_WT'; value = '2,3' }, @{ key = 'f_E'; value = '1,2' })
        keywords = '"data analyst" OR "data associate" OR MIS OR "power bi" OR annotation OR "technical support" OR "QA analyst"' + $ownOr } }
    @{ name = 'Indeed Kolkata'; kind = 'indeed'; actor = 'valig~indeed-jobs-scraper'; cap = 0.005; body = @{ country = 'in'; location = 'Kolkata, West Bengal'; datePosted = '1'; limit = 30
        title = '(data analyst OR MIS OR data associate OR "power bi" OR technical support OR tester)' } }
    @{ name = 'Naukri Kolkata'; kind = 'naukri'; actor = 'blackfalcondata~naukri-jobs-feed'; cap = 0.01; body = @{ searchQueries = @(@('data analyst', 'mis executive', 'data associate', 'technical support', 'software tester') + $own | Select-Object -Unique)
        location = 'Kolkata'; experience = '0-1'; freshness = 1; sortBy = 'date'; postedBy = 'Company'; maxResults = 40; fetchDetails = $true; descriptionFormat = 'text'; excludeEmptyFields = $true } }
)

$raw = New-Object Collections.ArrayList
$failed = New-Object Collections.ArrayList
if ($TestDir) {
    foreach ($f in Get-ChildItem $TestDir -Filter *.json) {
        $j = [IO.File]::ReadAllText($f.FullName, [Text.Encoding]::UTF8) | ConvertFrom-Json
        $kind = [regex]::Match($f.Name, '^[a-z]+').Value
        foreach ($x in $j.items) { [void]$raw.Add(@{ kind = $kind; x = $x }) }
    }
} else {
    $tokenFile = Join-Path $dir 'apify_token.dat'
    if (-not (Test-Path $tokenFile)) { Write-Result @{ ok = $false; setup = $true; error = 'Add your Apify token first. You only do this once.' }; exit }
    try {
        $sec = (Get-Content $tokenFile -Raw).Trim() | ConvertTo-SecureString
        $token = (New-Object Net.NetworkCredential('', $sec)).Password
    } catch { Write-Result @{ ok = $false; setup = $true; error = 'The saved Apify token cannot be read. Add it again.' }; exit }
    $jobs = foreach ($s in $searches) {
        $url = "https://api.apify.com/v2/acts/$($s.actor)/run-sync-get-dataset-items?timeout=90&maxTotalChargeUsd=" + $s.cap.ToString([Globalization.CultureInfo]::InvariantCulture)
        Start-Job -Name $s.name -ArgumentList $url, (ConvertTo-Json $s.body -Depth 6 -Compress), $token -ScriptBlock {
            param($url, $body, $token)
            [Net.ServicePointManager]::SecurityProtocol = [Net.ServicePointManager]::SecurityProtocol -bor [Net.SecurityProtocolType]::Tls12
            $w = New-Object Net.WebClient; $w.Encoding = [Text.Encoding]::UTF8
            $w.Headers['Content-Type'] = 'application/json'; $w.Headers['Authorization'] = "Bearer $token"
            try { 'OK' + $w.UploadString($url, 'POST', $body) }
            catch { $r = $_.Exception.InnerException.Response; if ($r) { 'ERR' + [int]$r.StatusCode } else { 'ERR0' } }
        }
    }
    [void]($jobs | Wait-Job -Timeout 110)
    foreach ($s in $searches) {
        $job = $jobs | Where-Object { $_.Name -eq $s.name }
        $out = if ($job.State -eq 'Completed') { "$(Receive-Job $job)" } else { 'ERR0' }
        if ($out.StartsWith('OK')) {
            try { $items = $out.Substring(2) | ConvertFrom-Json; foreach ($x in $items) { [void]$raw.Add(@{ kind = $s.kind; x = $x }) } }
            catch { [void]$failed.Add("$($s.name) (unreadable answer)") }
        } else {
            $why = switch ($out) { 'ERR401' { 'token not accepted' } 'ERR402' { 'Apify credit used up' } 'ERR403' { 'not allowed or limit reached' } default { 'no answer' } }
            [void]$failed.Add("$($s.name) ($why)")
        }
    }
    $jobs | Remove-Job -Force
    if ($failed.Count -eq $searches.Count) { Write-Result @{ ok = $false; error = "No source answered: $($failed -join '; ')" }; exit }
}

# ---------- rules ----------
$wanted = '(?i)\bdata\b|\bmis\b|report|\bbi\b|power ?bi|analytics|annotat|labell?ing|technical support|tech support|application support|product support|production support|service desk|help ?desk|\bqa\b|quality (analyst|assurance)|\btest(er|ing)\b|\bnoc\b|it support|(junior|associate|operations) analyst'
$badTitle = '(?i)\b(senior|sr|lead|manager|head|principal|architect|director|president|vp|staff|sales|telecall\w*|voice|counsell?or|trainer|faculty|developer|scientist|consultant|specialist|expert|l2|l3|ii|iii|field|collections?|accountant|recruiter)\b|data entry|data engineer|engineering|thai|japanese|german|french|spanish|korean|portuguese|arabic|mandarin'
$tooSenior = '(?i)\b(senior|sr|lead|manager|head|principal|architect|director|president|vp|l2|l3|ii|iii|sales|telecall\w*)\b'
$badText = '(?i)train(ing)? (the )?students|offline (trainer|training sessions)|classroom training|performance[- ]based (compensation|stipend|pay)|compensation:? ?performance|stipend[^.]{0,30}performance|commission[- ]only|registration fee|security deposit|telecall|cold call|sales target|lead generation|field (sales|visit|work)|inbound calls|outbound calls|voice (support|process)|(post[- ]?graduat\w+|master.?s|mba)[^.]{0,40}(mandatory|required|must)|master.?s degree or ph|fluency in (armenian|german|french|japanese|spanish|arabic|thai)'
# Optional: blocked_companies.txt, one company name per line
$blockFile = Join-Path $dir 'blocked_companies.txt'
$blocked = @(if (Test-Path $blockFile) { [IO.File]::ReadAllLines($blockFile) | ForEach-Object { $_.Trim() } | Where-Object { $_ } })
$skills = '(?i)\bsql\b', '(?i)excel|spreadsheet|google sheets', '(?i)power ?bi', '(?i)tableau|looker', '(?i)python', '(?i)\betl\b|pipeline', '(?i)data (quality|validation|cleaning|accuracy|cleansing)|clean[^.]{0,20}data', '(?i)annotat|labell?ing', '(?i)dashboard', '(?i)\breports?\b|reporting', '(?i)troubleshoot|ticket|incident'

# Lowest number of years asked for. -1 means the ad does not say.
function Get-MinYears([string]$t) {
    $found = @()
    foreach ($m in [regex]::Matches($t, '(?i)(\d{1,2})(?:\.\d)?\s*(?:\+|plus)?\s*(?:(?:-|\u2013|\u2014|to)\s*(\d{1,2})\s*\+?)?\s*(?:years?|yrs?)')) {
        $n = [int]$m.Groups[1].Value
        $a = [Math]::Max(0, $m.Index - 45); $before = $t.Substring($a, $m.Index - $a)
        $e = $m.Index + $m.Length; $after = $t.Substring($e, [Math]::Min(60, $t.Length - $e))
        if ($before -match '(?i)(over|for more than|past|last|celebrat\w+|nearly|almost)\s*$' -or $after -match '(?i)^[^.]{0,12}(old|of age|full[- ]?time educ|of (delivery|excellence|innovation|regular))') { continue }
        if ($m.Groups[2].Success -or $before -match '(?i)experience|minimum|\bmin\b|at least|require|qualif' -or $after -match '(?i)experience|\bexp\b|hands|relevant|\bin\b') { $found += $n }
    }
    if ($found.Count) { return ($found | Measure-Object -Maximum).Maximum }
    if ($t -match '(?i)freshers? (are |is )?(welcome|can|may|encouraged)|recent graduates?|\bfreshers\b|entry[- ]level') { return 0 }
    -1
}

$csvText = [IO.File]::ReadAllText($csvPath)
$seen = @{}
foreach ($r in (Import-Csv $csvPath -Encoding UTF8)) { $seen[("$($r.Company)|$($r.Role)").ToLowerInvariant()] = 1 }
$today = (Get-Date).ToString('yyyy-MM-dd'); $follow = (Get-Date).AddDays(7).ToString('yyyy-MM-dd')
$new = New-Object Collections.ArrayList
$why = @{}
function Add-Why($k) { $why[$k] = 1 + [int]$why[$k] }

foreach ($e in $raw) {
    $x = $e.x
    switch ($e.kind) {
        'linkedin' { $j = @{ co = $x.companyName; role = $x.title; loc = $x.location; day = $x.postedDate; url = $x.url; id = "$($x.id)"; text = $x.description; rec = $x.recruiterUrl; years = $null } }
        'indeed' { $city = Get-Val $x 'location.city'; $j = @{ co = (Get-Val $x 'employer.name'); role = $x.title; loc = $(if ($city) { $city } else { 'Kolkata area' }); day = $x.datePublished; url = $x.url; id = "$($x.key)"; text = (Get-Val $x 'description.text'); rec = ''; years = $null } }
        'naukri' { $j = @{ co = $x.companyName; role = $x.title; loc = $x.location; day = $x.createdDate; url = $x.portalUrl; id = "$($x.jobId)"; text = $x.description; rec = ''; years = $x.minimumExperience } }
        default { continue }
    }
    $co = Get-Clean $j.co; $role = Get-Clean $j.role; $loc = Get-Clean $j.loc; $text = "$($j.text)"
    if (-not $co -or -not $role -or "$($j.url)" -notmatch '^https://' -or -not $j.id) { Add-Why 'no company or link'; continue }
    $key = "$co|$role".ToLowerInvariant()
    if ($seen[$key] -or $csvText.Contains($j.id)) { Add-Why 'already in tracker'; continue }
    $mine = $false   # does the title contain all words of one of the user's own keywords?
    foreach ($k in $own) { if (-not @($k.Split(' ') | Where-Object { $role -notmatch ('(?i)(?<![\p{L}\p{N}])' + [regex]::Escape($_)) }).Count) { $mine = $true; break } }
    if ($role -match $tooSenior -or (-not $mine -and ($role -notmatch $wanted -or $role -match $badTitle))) { Add-Why 'different kind of job'; continue }
    if ($blocked -contains $co -or $text -match $badText) { Add-Why 'sales, voice or unclear pay'; continue }
    $min = Get-MinYears $text
    if ($null -ne $j.years -and "$($j.years)" -match '^\d+$') { $min = [Math]::Max($min, [int]$j.years) }
    if ($min -gt 1) { Add-Why 'needs more experience'; continue }
    $place = if ($loc -match '(?i)kolkata|howrah|salt lake|rajarhat|new ?town|bidhannagar') { 95 } elseif ($loc -match '(?i)remote|^india$') { 100 } else { 35 }
    if ($place -eq 95 -and $text -match '(?i)location\s*:?\s*(patna|mumbai|pune|hyderabad|bengaluru|bangalore|chennai|noida|gurugram|gurgaon|delhi|jaipur|ahmedabad)') { $place = 35; $loc = "$loc (ad text says $($Matches[1]))" }
    $n = @($skills | Where-Object { $text -match $_ }).Count
    $skill = [Math]::Min(100, 30 + 12 * $n)
    $fresh = switch ($min) { 0 { 95 } 1 { 50 } default { 60 } }
    $score = [Math]::Round(0.35 * $skill + 0.25 * $fresh + 0.15 * $place + 0.15 * 60 + 0.10 * 100, 1)
    if ($score -lt 60) { Add-Why 'low match'; continue }
    $seen[$key] = 1
    [void]$new.Add([pscustomobject][ordered]@{
        'Company' = $co; 'Role' = $role; 'Location' = $loc; 'Posted Date' = (Get-Day $j.day)
        'Match Score' = $score.ToString([Globalization.CultureInfo]::InvariantCulture); 'Application URL' = "$($j.url)"
        'Recruiter Profile' = $(if ("$($j.rec)" -match '^https://') { "$($j.rec)" } else { 'None confirmed' })
        'Application Status' = 'New'; 'Follow-up Date' = $follow
    })
}

if ($new.Count -and -not $DryRun) {
    try {
        $bom = [IO.File]::ReadAllBytes($csvPath)[0] -eq 0xEF
        $lines = ($new | ConvertTo-Csv -NoTypeInformation | Select-Object -Skip 1) -join "`r`n"
        [IO.File]::WriteAllText($csvPath, $csvText.TrimEnd("`r", "`n") + "`r`n" + $lines + "`r`n", (New-Object Text.UTF8Encoding($bom)))
    } catch { Write-Result @{ ok = $false; error = 'job_tracker.csv could not be saved. If it is open in Excel, close it and try again.' }; exit }
}
if (-not $DryRun) { [void](& (Join-Path $dir 'build_dashboard.ps1')) }
Write-Result @{ ok = $true; checked = $raw.Count; added = @($new | ForEach-Object { [pscustomobject]@{ company = $_.Company; role = $_.Role; location = $_.Location; score = $_.'Match Score' } }); failed = @($failed); skipped = [pscustomobject]$why }
