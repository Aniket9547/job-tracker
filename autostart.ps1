# Starts the job tracker program quietly whenever you sign in to Windows.
# To turn this off: powershell -ExecutionPolicy Bypass -File autostart.ps1 -Off
param([switch]$Off)
$lnk = Join-Path ([Environment]::GetFolderPath('Startup')) 'Job Tracker GitHub copy (background).lnk'
if ($Off) {
    if (Test-Path $lnk) { Remove-Item $lnk }
    "Autostart is off."; exit
}
$k = (New-Object -ComObject WScript.Shell).CreateShortcut($lnk)
$k.TargetPath = "$env:SystemRoot\System32\WindowsPowerShell\v1.0\powershell.exe"
$k.Arguments = "-NoProfile -ExecutionPolicy Bypass -WindowStyle Hidden -File `"$PSScriptRoot\job_server.ps1`" -NoBrowser"
$k.WorkingDirectory = $PSScriptRoot; $k.WindowStyle = 7
$k.Description = 'Runs the job tracker at http://localhost:8790/'
$k.Save()
"Autostart is on: $(Test-Path $lnk) $lnk"
