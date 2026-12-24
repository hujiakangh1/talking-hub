# Backs up the gateway's database into C:\talking-hub\backups while it runs,
# checks that the backup can be read, and copies it to BACKUP_COPY_DIR.
#   C:\talking-hub\ops\backup.ps1
# Runs daily from the task that install-ops.ps1 creates. A failure is recorded
# in backup-status.json, which monitor.ps1 turns into an alert.
# Settings: ops.env.example. SQLite, PostgreSQL and MySQL are supported.
param(
    [string]$InstallDir = (Split-Path $PSScriptRoot)
)
. (Join-Path $PSScriptRoot 'ops-common.ps1')

$lastSuccess = $null
if (Test-Path $backupStatusFile) {
    $lastSuccess = (Get-Content $backupStatusFile -Raw | ConvertFrom-Json).last_success
}
$problem = ''
$work = Join-Path $backupDir ('.work-' + [Guid]::NewGuid().ToString('N'))
try {
    # Left behind when an earlier run was killed.
    Get-ChildItem $backupDir -Directory -Filter '.work-*' | Where-Object { $_.LastWriteTime -lt (Get-Date).AddDays(-1) } |
        Remove-Item -Recurse -Force
    New-Item -ItemType Directory -Path $work | Out-Null
    $ops = Read-OpsSettings
    $gateway = Read-GatewaySettings
    $database = Get-GatewayDatabase $gateway
    Set-DatabaseEnvironment $database

    $name = 'talkinghub-{0:yyyy-MM-dd_HHmmss}{1}' -f (Get-Date), $database.Extension
    $raw = Join-Path $work 'raw'
    $finished = Join-Path $work $name
    Write-Host "Backing up the $($database.Type) database"
    if ($database.Type -eq 'sqlite') {
        [TalkingHub.Sqlite]::Backup($database.Path, $raw)
        # One self-contained file; the gateway turns WAL on again when it opens it.
        [TalkingHub.Sqlite]::Query($raw, 'PRAGMA journal_mode=DELETE') | Out-Null
        Compress-File $raw $finished
    } elseif ($database.Type -eq 'postgres') {
        Invoke-Native (Find-DatabaseTool $ops 'pg_dump.exe') @('--format=custom', '--no-password',
            "--file=$finished", $database.Name)
    } else {
        $mysqldump = Find-DatabaseTool $ops 'mysqldump.exe'
        $arguments = @('--no-defaults', "--host=$($database.Host)", "--port=$($database.Port)", "--user=$($database.User)",
            '--single-transaction', '--quick', '--hex-blob', '--no-tablespaces', '--default-character-set=utf8mb4')
        # Only MySQL's own mysqldump has this. Loading GTIDs needs extra rights.
        if ((& $mysqldump --no-defaults --help) -match '--set-gtid-purged') { $arguments += '--set-gtid-purged=OFF' }
        Invoke-Native $mysqldump ($arguments + @("--result-file=$raw", $database.Name))
        Compress-File $raw $finished
    }
    Remove-Item $raw -ErrorAction SilentlyContinue
    Test-Backup $ops $database $finished (Join-Path $work 'expanded')

    $target = Join-Path $backupDir $name
    Move-Item $finished $target
    $lastSuccess = [DateTime]::UtcNow.ToString('o')
    Write-Host ('Saved {0} ({1:N1} MB)' -f $target, ((Get-Item $target).Length / 1MB))

    $folders = @($backupDir)
    if ($ops['BACKUP_COPY_DIR']) {
        # Copied under another name first, so an interrupted copy never looks finished.
        $copy = Join-Path $ops['BACKUP_COPY_DIR'] $name
        try {
            Copy-Item $target "$copy.partial" -Force
            if ((Get-FileHash $target).Hash -ne (Get-FileHash "$copy.partial").Hash) { throw 'the copy differs' }
            Move-Item "$copy.partial" $copy
        } catch {
            throw "The backup was saved here but not copied to $($ops['BACKUP_COPY_DIR']): $_"
        }
        Write-Host "Copied to $copy"
        $folders += $ops['BACKUP_COPY_DIR']
    }
    # Only after a good backup, so failures never use up the old ones.
    $oldest = (Get-Date).AddDays(-[double]$ops['BACKUP_KEEP_DAYS'])
    Get-ChildItem $folders -File | Where-Object {
        $_.Name -match '^talkinghub-\d{4}-\d\d-\d\d_\d{6}\.' -and $_.LastWriteTime -lt $oldest
    } | Remove-Item -Force
} catch {
    $problem = "$_"
    Write-Host "Backup failed: $problem"
} finally {
    Remove-Item $work -Recurse -Force -ErrorAction SilentlyContinue
}

@{ last_success = $lastSuccess; error = $problem } | ConvertTo-Json | Set-Content $backupStatusFile -Encoding UTF8
if ($problem) { exit 1 }
