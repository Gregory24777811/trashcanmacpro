param(
    [ValidateSet('auto', 'wsl', 'docker')]
    [string]$Engine = 'auto'
)

$ErrorActionPreference = 'Stop'

$ScriptDir = Split-Path -Parent $MyInvocation.MyCommand.Path
$RepoRoot = Split-Path -Parent $ScriptDir

function Test-WslDistro {
    $wsl = Get-Command wsl.exe -ErrorAction SilentlyContinue
    if (-not $wsl) { return $null }
    $raw = & wsl.exe -l -q 2>$null
    if ($LASTEXITCODE -ne 0 -or -not $raw) { return $null }
    $distros = $raw | ForEach-Object { ($_ -replace "`0", '').Trim() } | Where-Object { $_ -ne '' }
    if ($distros.Count -gt 0) {
        return $distros[0]
    }
    return $null
}

function ConvertTo-WslPath {
    param([string]$WinPath)
    $normalized = $WinPath -replace '\\', '/'
    if ($normalized -match '^([A-Za-z]):/(.*)$') {
        $drive = $matches[1].ToLower()
        return "/mnt/$drive/$($matches[2])"
    }
    throw "Cannot convert path to WSL format: $WinPath"
}

$useEngine = $Engine
$wslDistro = Test-WslDistro
$dockerCmd = Get-Command docker -ErrorAction SilentlyContinue

if ($useEngine -eq 'auto') {
    if ($wslDistro) {
        $useEngine = 'wsl'
    } elseif ($dockerCmd) {
        $useEngine = 'docker'
    } else {
        Write-Host "No installed WSL2 Linux distro or Docker engine detected." -ForegroundColor Yellow
        Write-Host ""
        Write-Host "To install Debian in WSL2 (recommended), run in an Administrator PowerShell:" -ForegroundColor Cyan
        Write-Host "  wsl --install -d Debian"
        Write-Host ""
        Write-Host "After Debian finishes installing, re-run:" -ForegroundColor Cyan
        Write-Host "  .\iso\build-iso-windows.ps1"
        exit 1
    }
}

if ($useEngine -eq 'wsl') {
    if (-not $wslDistro) {
        Write-Error "No WSL2 distro is installed. Run 'wsl --install -d Debian' first."
    }
    $wslRepo = ConvertTo-WslPath -WinPath $RepoRoot
    Write-Host "Building TrashCan OS ISO inside WSL2 distro '$wslDistro'..." -ForegroundColor Green
    $cmd = "cd '$wslRepo' && sudo bash -c 'apt-get update && apt-get install -y --no-install-recommends live-build debootstrap squashfs-tools xorriso grub-efi-amd64-bin grub-pc-bin mtools dosfstools ca-certificates curl rsync python3 && bash iso/build-iso.sh'"
    & wsl.exe -d $wslDistro -- bash -lc $cmd
    if ($LASTEXITCODE -ne 0) {
        throw "WSL ISO build failed with exit code $LASTEXITCODE."
    }
} elseif ($useEngine -eq 'docker') {
    if (-not $dockerCmd) {
        Write-Error "Docker is not installed or not in PATH."
    }
    Write-Host "Building TrashCan OS ISO inside privileged Docker container..." -ForegroundColor Green
    & docker build -t trashcan-os-builder "$ScriptDir"
    if ($LASTEXITCODE -ne 0) { throw "Docker image build failed." }
    & docker run --rm --privileged -v "${RepoRoot}:/workspace" trashcan-os-builder
    if ($LASTEXITCODE -ne 0) { throw "Docker ISO build failed." }
}

Write-Host ""
Write-Host "Done! Check $RepoRoot\iso\out\ for the bootable ISO and SHA256 checksum." -ForegroundColor Green
