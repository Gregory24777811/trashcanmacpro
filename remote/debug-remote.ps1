param(
    [string]$HostName = 'trashcanos.local',
    [string]$User = 'trashcan',
    [int]$JournalLines = 100
)

$ErrorActionPreference = 'Stop'

$ScriptDir = Split-Path -Parent $MyInvocation.MyCommand.Path
$RepoRoot = Split-Path -Parent $ScriptDir
$LogsDir = Join-Path $RepoRoot 'logs'
if (-not (Test-Path $LogsDir)) {
    New-Item -ItemType Directory -Path $LogsDir | Out-Null
}

$timestamp = Get-Date -Format 'yyyyMMdd-HHmmss'
$logFile = Join-Path $LogsDir "remote-debug-$timestamp.txt"
$Target = "$User@$HostName"

Write-Host "Collecting remote diagnostics from $Target..." -ForegroundColor Cyan

$remoteCmd = @"
echo '### TRASHCAN DIAG ###'
if [ -x /usr/local/bin/trashcan-diag ]; then /usr/local/bin/trashcan-diag; else uname -a; lspci -nnk | grep -A3 -E 'VGA|3D'; fi
echo ''
echo '### DMESG (AMDGPU / RADEON / APPLESMC / AUDIO / BINDER) ###'
(sudo -n dmesg 2>/dev/null || dmesg 2>/dev/null || echo 'dmesg unavailable without sudo') | grep -iE 'amdgpu|radeon|tahiti|applesmc|snd_hda|cirrus|binder|brcm' | tail -n 120
echo ''
echo '### SYSTEMD JOURNALS ###'
journalctl -u trashcan-gpu-bind -u waydroid-container -u mbpfan -u lightdm -u seatd --no-pager -n $JournalLines 2>&1 || true
echo ''
echo '### SESSION LOGS ###'
tail -n 40 /tmp/trashcan-session-*.log /tmp/trashcan-dedicated-*.log 2>/dev/null || echo 'no session logs yet'
"@

$output = & ssh $Target $remoteCmd 2>&1
$exitCode = $LASTEXITCODE
$output | Out-File -FilePath $logFile -Encoding UTF8

if ($exitCode -ne 0) {
    Write-Warning "SSH returned exit code $exitCode. Partial output saved to $logFile"
} else {
    Write-Host "Saved diagnostic bundle to: $logFile" -ForegroundColor Green
}

Write-Output "Log file: $logFile"
