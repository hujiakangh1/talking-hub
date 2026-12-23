# Replaces the running gateway with a new exe and checks that it answers.
# If it does not, the previous exe is put back and the script fails.
#   .\deploy\windows\deploy.ps1 -ExePath build\new-api.exe
# To go back by hand, pass a file from C:\talking-hub\releases as -ExePath.
# Needs the rights listed in README.md. Never touches data\ (settings, database).
param(
    [Parameter(Mandatory = $true)][string]$ExePath,
    [string]$InstallDir = 'C:\talking-hub',
    [string]$ServiceName = 'talking-hub',
    [int]$HealthTimeoutSeconds = 180,
    [int]$KeepReleases = 5
)
$ErrorActionPreference = 'Stop'
$ProgressPreference = 'SilentlyContinue'

$dataDir = Join-Path $InstallDir 'data'
$releaseDir = Join-Path $InstallDir 'releases'
$current = Join-Path $InstallDir 'new-api.exe'

# The version an exe will report in /api/status; empty for one built without a
# version. Also proves that it runs here.
function Get-ExeVersion([string]$Path) {
    Push-Location $dataDir
    try {
        $version = & $Path --version | Select-Object -Last 1
        if ($LASTEXITCODE -ne 0 -or $null -eq $version) { throw "$Path --version failed" }
        return $version.Trim()
    } finally {
        Pop-Location
    }
}

# Stops the service and puts $Source in place of the current exe. Windows may
# restart a crashed gateway in between and lock the file, so this retries.
function Install-Exe([string]$Source) {
    for ($attempt = 1; ; $attempt++) {
        try {
            Stop-Service $ServiceName -Force
            (Get-Service $ServiceName).WaitForStatus('Stopped', [TimeSpan]::FromSeconds(90))
            Copy-Item $Source $current -Force
            return
        } catch {
            if ($attempt -ge 10) { throw }
            Start-Sleep -Seconds 2
        }
    }
}

function Test-Gateway([string]$Version) {
    try { Start-Service $ServiceName } catch { Write-Host "Start: $_" }
    $deadline = (Get-Date).AddSeconds($HealthTimeoutSeconds)
    while ((Get-Date) -lt $deadline) {
        try {
            $status = Invoke-RestMethod -Uri "$baseUrl/api/status" -TimeoutSec 5
            if ($status.success -and $status.data.version -eq $Version) { return $true }
        } catch {
            Write-Verbose "$_"
        }
        Start-Sleep -Seconds 2
    }
    return $false
}

$ExePath = (Resolve-Path $ExePath).Path
if (-not (Get-Service $ServiceName -ErrorAction SilentlyContinue)) {
    throw "Service $ServiceName does not exist. Run deploy\windows\install.ps1 first."
}

$settings = @{ PORT = '3000'; HOST = '127.0.0.1' }
foreach ($line in Get-Content (Join-Path $dataDir '.env')) {
    if ($line -match '^\s*(PORT|HOST)\s*=\s*["'']?([^\s"''#]+)') { $settings[$Matches[1]] = $Matches[2] }
}
if ($settings.HOST -eq '0.0.0.0') { $settings.HOST = '127.0.0.1' }
$baseUrl = "http://$($settings.HOST):$($settings.PORT)"

# Jenkins may have its own VERSION; the service will not see it.
Remove-Item Env:VERSION -ErrorAction SilentlyContinue
$newVersion = Get-ExeVersion $ExePath
Write-Host "Deploying $newVersion"

$backup = $null
if (Test-Path $current) {
    $oldVersion = Get-ExeVersion $current
    $label = if ($oldVersion) { $oldVersion } else { 'unversioned' }
    $backup = Join-Path $releaseDir ('{0:yyyyMMdd-HHmmss}_{1}.exe' -f (Get-Date), $label)
    Copy-Item $current $backup
}

$problem = "$newVersion did not answer at $baseUrl within $HealthTimeoutSeconds seconds"
try {
    Install-Exe $ExePath
    $healthy = Test-Gateway $newVersion
} catch {
    $problem = "$_"
    $healthy = $false
}

if ($healthy) {
    Get-ChildItem $releaseDir -Filter '*.exe' | Sort-Object Name -Descending |
        Select-Object -Skip $KeepReleases | Remove-Item -Force
    Write-Host "$newVersion is running."
    exit 0
}

Write-Host "Deployment failed: $problem. See $InstallDir\logs."
if (-not $backup) {
    Stop-Service $ServiceName -Force
    Remove-Item $current -Force -ErrorAction SilentlyContinue
    throw 'There is no previous version to go back to. The service is stopped.'
}
Write-Host "Going back to $oldVersion"
Install-Exe $backup
if (-not (Test-Gateway $oldVersion)) {
    throw "The previous version $oldVersion does not answer either. The site is down."
}
Remove-Item $backup -Force
throw "$newVersion was not deployed. $oldVersion is running again."
