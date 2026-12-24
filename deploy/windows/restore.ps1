# Replaces the gateway's database with a backup made by backup.ps1.
#   C:\talking-hub\ops\restore.ps1 -File C:\talking-hub\backups\talkinghub-2026-12-24_030000.db.gz
# The gateway is stopped meanwhile. The current data is saved in backups\ first.
param(
    [Parameter(Mandatory = $true)][string]$File,
    [string]$InstallDir = (Split-Path $PSScriptRoot),
    [string]$ServiceName = 'talking-hub',
    # Do not ask for confirmation.
    [switch]$Force,
    # PostgreSQL and MySQL: go on without saving the current data, for a
    # database that is too broken to be backed up.
    [switch]$SkipSafetyBackup
)
. (Join-Path $PSScriptRoot 'ops-common.ps1')

$File = (Resolve-Path $File).Path
$ops = Read-OpsSettings
$gateway = Read-GatewaySettings
$database = Get-GatewayDatabase $gateway
Set-DatabaseEnvironment $database
if (-not $File.EndsWith($database.Extension)) {
    throw "The gateway uses $($database.Type), whose backups end in $($database.Extension)."
}
if (-not $Force) {
    $answer = Read-Host "This replaces ALL data in the gateway's $($database.Type) database with $File. Type 'restore' to continue"
    if ($answer -ne 'restore') { throw 'Cancelled.' }
}

$work = Join-Path $backupDir ('.work-' + [Guid]::NewGuid().ToString('N'))
New-Item -ItemType Directory -Path $work | Out-Null
try {
    $expanded = Join-Path $work 'expanded'
    Test-Backup $ops $database $File $expanded

    Stop-Service $ServiceName -Force
    (Get-Service $ServiceName).WaitForStatus('Stopped', [TimeSpan]::FromSeconds(90))
    try {
        if ($database.Type -eq 'sqlite') {
            # Set aside as files, which also works for a damaged database.
            $aside = Join-Path $backupDir ('before-restore-{0:yyyy-MM-dd_HHmmss}' -f (Get-Date))
            New-Item -ItemType Directory -Path $aside | Out-Null
            foreach ($suffix in '', '-wal', '-shm') {
                if (Test-Path "$($database.Path)$suffix") { Move-Item "$($database.Path)$suffix" $aside }
            }
            Write-Host "The previous database is in $aside"
            try {
                Copy-Item $expanded $database.Path
            } catch {
                Copy-Item (Join-Path $aside '*') (Split-Path $database.Path) -Force
                throw
            }
        } else {
            if (-not $SkipSafetyBackup) {
                & powershell.exe -NoProfile -ExecutionPolicy Bypass -File (Join-Path $PSScriptRoot 'backup.ps1') -InstallDir $InstallDir | Out-Host
                if ($LASTEXITCODE -ne 0) { throw 'Saving the current data failed. Nothing was changed.' }
            }
            if ($database.Type -eq 'postgres') {
                # One transaction: if it fails, the database stays as it was.
                Invoke-Native (Find-DatabaseTool $ops 'pg_restore.exe') @('--clean', '--if-exists', '--no-owner',
                    '--single-transaction', '--no-password', "--dbname=$($database.Name)", $File)
            } else {
                $mysql = Start-Process (Find-DatabaseTool $ops 'mysql.exe') -NoNewWindow -Wait -PassThru `
                    -RedirectStandardInput $expanded -ArgumentList @('--no-defaults', "--host=$($database.Host)",
                        "--port=$($database.Port)", "`"--user=$($database.User)`"", '--default-character-set=utf8mb4',
                        "`"$($database.Name)`"")
                if ($mysql.ExitCode -ne 0) {
                    throw 'Loading the backup failed part way. Restore the backup that was just made to go back.'
                }
            }
        }
        if ($gateway['REDIS_CONN_STRING']) {
            # Redis keeps copies of rows (balances, tokens) for SYNC_FREQUENCY seconds.
            $seconds = 60
            if ($gateway['SYNC_FREQUENCY']) { $seconds = [int]$gateway['SYNC_FREQUENCY'] }
            Write-Host "Waiting $seconds seconds for old data in Redis to expire"
            Start-Sleep -Seconds $seconds
        }
    } finally {
        Start-Service $ServiceName
    }
} finally {
    Remove-Item $work -Recurse -Force -ErrorAction SilentlyContinue
}

$url = Get-LocalGatewayUrl $gateway
$deadline = (Get-Date).AddSeconds(180)
while ($problem = Test-GatewayUrl $url) {
    if ((Get-Date) -gt $deadline) { throw "The data was restored, but the gateway does not answer at ${url}: $problem" }
    Start-Sleep -Seconds 2
}
Write-Host "Restored from $File. The gateway is running."
