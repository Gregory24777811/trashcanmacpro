param(
    [string]$HostName = 'trashcanos.local',
    [string]$User = 'trashcan',
    [ValidateSet('macpro61-d700', 'generic-x86_64')]
    [string]$Profile = 'macpro61-d700',
    [ValidateSet('libndk', 'libhoudini')]
    [string]$ArmTranslator = 'libndk',
    [switch]$SkipWaydroidInit
)

$ErrorActionPreference = 'Stop'

$ScriptDir = Split-Path -Parent $MyInvocation.MyCommand.Path
$RepoRoot = Split-Path -Parent $ScriptDir
$Target = "$User@$HostName"

Write-Host "=== Deploying TrashCan OS to $Target ===" -ForegroundColor Green
Write-Host "Profile: $Profile | ARM Translator: $ArmTranslator | Skip Waydroid Init: $SkipWaydroidInit"

$tarCmd = Get-Command tar -ErrorAction SilentlyContinue
$sshCmd = Get-Command ssh -ErrorAction SilentlyContinue
if (-not $sshCmd) {
    Write-Error "OpenSSH client (ssh) not found in PATH."
}
if (-not $tarCmd) {
    Write-Error "tar not found in PATH."
}

$stagingArchive = Join-Path $env:TEMP "trashcan-os-deploy.tar.gz"
if (Test-Path $stagingArchive) { Remove-Item -Force $stagingArchive }

Write-Host "[1/3] Packing repository (excluding iso/work, iso/out, logs)..." -ForegroundColor Cyan
& tar -czf $stagingArchive `
    --exclude='iso/work' `
    --exclude='iso/out' `
    --exclude='logs' `
    --exclude='__pycache__' `
    -C $RepoRoot .
if ($LASTEXITCODE -ne 0) {
    throw "Failed to create deployment archive."
}

try {
    Write-Host "[2/3] Uploading archive to ${Target}:/tmp/trashcan-os-deploy.tar.gz..." -ForegroundColor Cyan
    & scp $stagingArchive "${Target}:/tmp/trashcan-os-deploy.tar.gz"
    if ($LASTEXITCODE -ne 0) {
        throw "SCP upload failed."
    }

    $skipFlag = if ($SkipWaydroidInit) { '--skip-waydroid-init' } else { '' }
    $remoteCmd = "set -e; rm -rf /tmp/trashcan-os && mkdir -p /tmp/trashcan-os && tar -xzf /tmp/trashcan-os-deploy.tar.gz -C /tmp/trashcan-os && rm -f /tmp/trashcan-os-deploy.tar.gz && sudo bash /tmp/trashcan-os/scripts/install.sh --profile $Profile --user $User --arm-translator $ArmTranslator $skipFlag && /usr/local/bin/trashcan-diag"

    Write-Host "[3/3] Running remote installer and diagnostics on $Target..." -ForegroundColor Cyan
    & ssh -t $Target $remoteCmd
    if ($LASTEXITCODE -ne 0) {
        throw "Remote installation exited with code $LASTEXITCODE."
    }
} finally {
    if (Test-Path $stagingArchive) { Remove-Item -Force $stagingArchive }
}

Write-Host ""
Write-Host "Deployment finished! Reboot the Mac Pro when ready: ssh $Target 'sudo reboot'" -ForegroundColor Green
