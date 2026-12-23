param(
    [Parameter(Mandatory = $true)]
    [string]$WorkerDir,
    [string]$HostName = 'trashcanos.local',
    [string]$User = 'trashcan',
    [int]$Port = 7861
)

$ErrorActionPreference = 'Stop'

if (-not (Test-Path -Path $WorkerDir -PathType Container)) {
    Write-Error "Worker directory not found: $WorkerDir"
}

$sshCmd = Get-Command ssh -ErrorAction SilentlyContinue
$scpCmd = Get-Command scp -ErrorAction SilentlyContinue
$tarCmd = Get-Command tar -ErrorAction SilentlyContinue
if (-not $sshCmd -or -not $scpCmd -or -not $tarCmd) {
    Write-Error "Requires ssh, scp, and tar in PATH."
}

$Target = "$User@$HostName"
$stagingArchive = Join-Path $env:TEMP "cylintlyne-worker-payload.tar.gz"
if (Test-Path $stagingArchive) { Remove-Item -Force $stagingArchive }

Write-Host "=== Syncing Cylintlyne 99 Render Worker to $Target ===" -ForegroundColor Green
Write-Host "[1/3] Packing '$WorkerDir'..." -ForegroundColor Cyan
& tar -czf $stagingArchive -C $WorkerDir .
if ($LASTEXITCODE -ne 0) {
    throw "Failed to archive $WorkerDir"
}

try {
    Write-Host "[2/3] Uploading archive to ${Target}:/tmp/cylintlyne-worker-payload.tar.gz..." -ForegroundColor Cyan
    & scp $stagingArchive "${Target}:/tmp/cylintlyne-worker-payload.tar.gz"
    if ($LASTEXITCODE -ne 0) {
        throw "SCP upload failed."
    }

    $remoteCmd = "set -e; rm -rf /tmp/cylintlyne-worker-src && mkdir -p /tmp/cylintlyne-worker-src && tar -xzf /tmp/cylintlyne-worker-payload.tar.gz -C /tmp/cylintlyne-worker-src && rm -f /tmp/cylintlyne-worker-payload.tar.gz && sudo /usr/local/bin/trashcan-cylintlyne-setup --source /tmp/cylintlyne-worker-src --user $User --port $Port && rm -rf /tmp/cylintlyne-worker-src"
    Write-Host "[3/3] Provisioning and starting cylintlyne-worker.service on $Target..." -ForegroundColor Cyan
    & ssh -t $Target $remoteCmd
    if ($LASTEXITCODE -ne 0) {
        throw "Remote worker setup failed with exit code $LASTEXITCODE."
    }
} finally {
    if (Test-Path $stagingArchive) { Remove-Item -Force $stagingArchive }
}

Write-Host ""
Write-Host "Cylintlyne 99 Render Worker synced! Point Video Lab on your iMac to:" -ForegroundColor Green
Write-Host "  http://${HostName}:${Port}" -ForegroundColor Cyan
