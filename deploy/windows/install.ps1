# Sets up the gateway's Windows service. Run once in an elevated PowerShell;
# running it again is safe and keeps .env, the data and the running gateway.
# The first Jenkins build then puts the program in place and starts it.
#   .\deploy\windows\install.ps1
param(
    [string]$InstallDir = 'C:\talking-hub',
    [string]$ServiceName = 'talking-hub',
    # A copy of WinSW-x64.exe v2.12.0, for servers that cannot reach GitHub.
    [string]$WinSWPath = ''
)
$ErrorActionPreference = 'Stop'
$ProgressPreference = 'SilentlyContinue'

$winswUrl = 'https://github.com/winsw/winsw/releases/download/v2.12.0/WinSW-x64.exe'
$winswSha256 = '05B82D46AD331CC16BDC00DE5C6332C1EF818DF8CEEFCD49C726553209B3A0DA'

function Invoke-Native([string]$Command, [string[]]$Arguments) {
    & $Command @Arguments | Out-Host
    if ($LASTEXITCODE -ne 0) { throw "$Command $($Arguments[0]) failed with exit code $LASTEXITCODE" }
}

$principal = [Security.Principal.WindowsPrincipal][Security.Principal.WindowsIdentity]::GetCurrent()
if (-not $principal.IsInRole([Security.Principal.WindowsBuiltInRole]::Administrator)) {
    throw 'Run this script in an elevated PowerShell (Run as administrator).'
}

$dataDir = Join-Path $InstallDir 'data'
$logDir = Join-Path $InstallDir 'logs'
foreach ($dir in $InstallDir, $dataDir, $logDir, (Join-Path $InstallDir 'releases')) {
    New-Item -ItemType Directory -Path $dir -Force | Out-Null
}
# Only SYSTEM (S-1-5-18) and Administrators (S-1-5-32-544); the service gets
# its own rights below. .env and the database hold every key and user.
Invoke-Native 'icacls.exe' @($InstallDir, '/inheritance:r', '/grant:r',
    '*S-1-5-18:(OI)(CI)F', '*S-1-5-32-544:(OI)(CI)F', '/Q')

$wrapper = Join-Path $InstallDir "$ServiceName-service.exe"
if (-not (Test-Path $wrapper)) {
    $download = "$wrapper.download"
    if ($WinSWPath) {
        Copy-Item $WinSWPath $download -Force
    } else {
        [Net.ServicePointManager]::SecurityProtocol = [Net.SecurityProtocolType]::Tls12
        Invoke-WebRequest -Uri $winswUrl -OutFile $download -UseBasicParsing
    }
    if ((Get-FileHash $download -Algorithm SHA256).Hash -ne $winswSha256) {
        Remove-Item $download -Force
        throw 'WinSW-x64.exe is not the expected v2.12.0 file.'
    }
    Move-Item $download $wrapper
}

$xml = (Get-Content (Join-Path $PSScriptRoot 'service.xml') -Raw).Replace('{{SERVICE_NAME}}', $ServiceName)
Set-Content -Path (Join-Path $InstallDir "$ServiceName-service.xml") -Value $xml -Encoding ascii

if (-not (Get-Service $ServiceName -ErrorAction SilentlyContinue)) {
    Invoke-Native $wrapper @('install')
}
# A virtual account without a password, instead of the all-powerful LocalSystem.
Invoke-Native 'sc.exe' @('config', $ServiceName, 'obj=', "NT SERVICE\$ServiceName")
Invoke-Native 'icacls.exe' @($InstallDir, '/grant', "NT SERVICE\${ServiceName}:(OI)(CI)RX", '/Q')
foreach ($dir in $dataDir, $logDir) {
    Invoke-Native 'icacls.exe' @($dir, '/grant', "NT SERVICE\${ServiceName}:(OI)(CI)M", '/Q')
}

$envFile = Join-Path $dataDir '.env'
if (-not (Test-Path $envFile)) {
    $bytes = New-Object byte[] 32
    $rng = [Security.Cryptography.RandomNumberGenerator]::Create()
    $rng.GetBytes($bytes)
    $rng.Dispose()
    $secret = -join ($bytes | ForEach-Object { $_.ToString('x2') })
    (Get-Content (Join-Path $PSScriptRoot 'env.example') -Raw).Replace('{{SESSION_SECRET}}', $secret) |
        Set-Content -Path $envFile -Encoding ascii
    Write-Host "Created $envFile. Review it before the first deployment."
}
Write-Host "Service $ServiceName is installed in $InstallDir."
