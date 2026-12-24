# Tests deploy/windows/ against a real Windows service. Needs an elevated
# Windows PowerShell 5.1, Go and Bun. Used by .github/workflows/deploy-check.yml.
# Do not run it on a production server: it installs and removes a service.
$ErrorActionPreference = 'Stop'
$ProgressPreference = 'SilentlyContinue'

$repo = (Resolve-Path (Join-Path $PSScriptRoot '..\..')).Path
$scripts = Join-Path $repo 'deploy\windows'
$work = Join-Path $env:TEMP 'talking-hub-test'
$installDir = Join-Path $work 'install'
$service = 'talking-hub-test'
$port = 3999

function Assert($Condition, [string]$Message) {
    if (-not $Condition) { throw "FAILED: $Message" }
    Write-Host "ok: $Message"
}

# Runs a script the way Jenkins does, in its own process, and returns its exit code.
function Invoke-Script([string]$Name, [string[]]$Arguments) {
    & powershell.exe -NoProfile -ExecutionPolicy Bypass -File (Join-Path $scripts $Name) @Arguments | Out-Host
    return $LASTEXITCODE
}

function Invoke-Deploy([string]$ExePath) {
    return Invoke-Script 'deploy.ps1' @('-ExePath', $ExePath, '-InstallDir', $installDir,
        '-ServiceName', $service, '-HealthTimeoutSeconds', '60', '-KeepReleases', '2')
}

function Get-RunningVersion {
    return (Invoke-RestMethod -Uri "http://127.0.0.1:$port/api/status" -TimeoutSec 5).data.version
}

function Build-Go([string]$Package, [string]$Output, [string]$Version) {
    $env:CGO_ENABLED = '0'
    & go build -o $Output -ldflags "-X github.com/QuantumNous/new-api/common.Version=$Version" $Package
    if ($LASTEXITCODE -ne 0) { throw "go build failed for $Package" }
}

function Get-SetupDone {
    return (Invoke-RestMethod -Uri "http://127.0.0.1:$port/api/status" -TimeoutSec 5).data.setup
}

function Set-Setting([string]$File, [string[]]$Lines) {
    # The last value of a name wins.
    Add-Content -Path $File -Value $Lines -Encoding ascii
}

function Invoke-Backup {
    return Invoke-Script 'backup.ps1' @('-InstallDir', $installDir)
}

function Get-NewestBackup {
    return (Get-ChildItem (Join-Path $installDir 'backups') -File | Sort-Object Name | Select-Object -Last 1).FullName
}

# Backs up an empty gateway and an initialized one, then restores both.
function Test-BackupAndRestore([string]$Type, [string]$Extension) {
    Assert (-not (Get-SetupDone)) "$Type`: the gateway starts empty"
    Assert ((Invoke-Backup) -eq 0) "$Type`: backup.ps1 succeeds while the gateway runs"
    $empty = Get-NewestBackup
    Assert ($empty.EndsWith($Extension)) "$Type`: the backup is a $Extension file"
    $setup = @{ username = 'root'; password = 'Backup-Test-2026!'; confirmPassword = 'Backup-Test-2026!' } | ConvertTo-Json
    $reply = Invoke-RestMethod -Uri "http://127.0.0.1:$port/api/setup" -Method Post -Body $setup -ContentType 'application/json'
    Assert $reply.success "$Type`: the gateway is initialized"
    Assert ((Invoke-Backup) -eq 0) "$Type`: backup.ps1 succeeds again"
    $full = Get-NewestBackup
    $restore = @('-InstallDir', $installDir, '-ServiceName', $service, '-Force', '-File')
    Assert ((Invoke-Script 'restore.ps1' ($restore + $empty)) -eq 0) "$Type`: restoring the first backup succeeds"
    Assert (-not (Get-SetupDone)) "$Type`: the gateway is empty again"
    Assert ((Invoke-Script 'restore.ps1' ($restore + $full)) -eq 0) "$Type`: restoring the second backup succeeds"
    Assert (Get-SetupDone) "$Type`: the data is back"
}

# Points the gateway at another database and waits until it answers.
function Use-Database([string]$Dsn) {
    Set-Setting $envFile @("SQL_DSN=$Dsn")
    Restart-Service $service
    foreach ($attempt in 1..60) {
        try { Get-RunningVersion | Out-Null; return } catch { Start-Sleep -Seconds 2 }
    }
    throw 'FAILED: the gateway did not start with the new database'
}

function Invoke-Monitor([string[]]$Arguments) {
    return Invoke-Script 'monitor.ps1' (@('-InstallDir', $installDir, '-ServiceName', $service, '-GraceSeconds', '0') + $Arguments)
}

# The mails received since the last call, decoded.
function Receive-Mail {
    Get-ChildItem $mailDir -Filter '*.eml' | Sort-Object Name | ForEach-Object {
        $head, $body = (Get-Content $_.FullName -Raw) -split "`r?`n`r?`n", 2
        $subject = [regex]::Match($head, 'Subject: =\?UTF-8\?B\?(.+)\?=').Groups[1].Value
        $utf8 = [Text.Encoding]::UTF8
        $utf8.GetString([Convert]::FromBase64String($subject)) + "`n" + $utf8.GetString([Convert]::FromBase64String($body))
        Remove-Item $_.FullName
    }
}

if (Test-Path $work) { Remove-Item $work -Recurse -Force }
New-Item -ItemType Directory -Path $work | Out-Null
Set-Location $repo

try {
    Write-Host '=== build.ps1'
    $first = Join-Path $work 'first.exe'
    Assert ((Invoke-Script 'build.ps1' @('-Output', $first)) -eq 0) 'build.ps1 succeeds'
    $firstVersion = & $first --version | Select-Object -Last 1
    $sha = & git rev-parse --short HEAD
    Assert ($firstVersion -like "*-$sha") "the exe reports its commit ($firstVersion)"

    # The frontend is built now, so only the version differs in this one. It has
    # none, like a gateway that was built by hand before Jenkins took over.
    $second = Join-Path $work 'second.exe'
    Build-Go '.' $second ''

    # Reports a version but exits at once when run as the gateway.
    $crashSource = Join-Path $work 'crash.go'
    @'
package main

import (
	"fmt"
	"os"
)

func main() {
	if len(os.Args) > 1 && os.Args[1] == "--version" {
		fmt.Println("crash")
		return
	}
	os.Exit(1)
}
'@ | Set-Content -Path $crashSource -Encoding ascii
    $crash = Join-Path $work 'crash.exe'
    Build-Go $crashSource $crash ''
    $garbage = Join-Path $work 'garbage.exe'
    'not a program' | Set-Content -Path $garbage -Encoding ascii

    Write-Host '=== install.ps1'
    $installArgs = @('-InstallDir', $installDir, '-ServiceName', $service)
    Assert ((Invoke-Script 'install.ps1' $installArgs) -eq 0) 'install.ps1 succeeds'
    $envFile = Join-Path $installDir 'data\.env'
    Assert ((Get-Content $envFile -Raw) -match 'SESSION_SECRET=[0-9a-f]{64}') '.env has a random session secret'
    Add-Content -Path $envFile -Value "PORT=$port" -Encoding ascii
    $envHash = (Get-FileHash $envFile).Hash
    $info = Get-CimInstance Win32_Service -Filter "Name='$service'"
    Assert ($info.StartName -eq "NT SERVICE\$service") 'the service runs under its own low-privilege account'
    Assert ($info.StartMode -eq 'Auto') 'the service starts with Windows'
    $readers = (Get-Acl $envFile).Access.IdentityReference.Value
    Assert (-not ($readers -match 'Users$|Everyone')) 'ordinary users cannot read .env'

    Write-Host '=== first deploy that fails has nothing to go back to'
    Assert ((Invoke-Deploy $crash) -ne 0) 'the deploy fails'
    Assert ((Get-Service $service).Status -eq 'Stopped') 'the service is left stopped'
    Assert (-not (Test-Path (Join-Path $installDir 'new-api.exe'))) 'the broken exe is removed'

    Write-Host '=== first deploy'
    Assert ((Invoke-Deploy $first) -eq 0) 'the deploy succeeds'
    Assert ((Get-RunningVersion) -eq $firstVersion) 'the new version answers'
    Assert (Test-Path (Join-Path $installDir 'data\one-api.db')) 'the database is in data\'

    Write-Host '=== an exe that cannot run is refused before the service stops'
    $before = (Get-Process new-api).Id
    Assert ((Invoke-Deploy $garbage) -ne 0) 'the deploy fails'
    Assert ((Get-Process new-api).Id -eq $before) 'the running process was not touched'

    Write-Host '=== a version that crashes is rolled back'
    Assert ((Invoke-Deploy $crash) -ne 0) 'the deploy fails'
    Assert ((Get-RunningVersion) -eq $firstVersion) 'the previous version answers again'

    Write-Host '=== second deploy'
    Assert ((Invoke-Deploy $second) -eq 0) 'the deploy succeeds'
    Assert ((Get-RunningVersion) -eq '') 'the new version answers'
    $logs = Get-ChildItem (Join-Path $installDir 'logs') -File | Get-Content
    Assert ($logs -match 'server exited') 'the gateway was shut down cleanly, not killed'

    Write-Host '=== rolling back by hand and pruning'
    $backup = Get-ChildItem (Join-Path $installDir 'releases') -Filter "*$firstVersion.exe" | Select-Object -First 1
    Assert ($null -ne $backup) 'the replaced version is kept in releases\'
    Assert ((Invoke-Deploy $backup.FullName) -eq 0) 'deploying a kept release succeeds'
    Assert ((Get-RunningVersion) -eq $firstVersion) 'the old version answers'
    Assert (Test-Path (Join-Path $installDir 'releases\*_unversioned.exe')) 'an exe without a version is kept too'
    Assert ((Invoke-Deploy $second) -eq 0) 'another deploy succeeds'
    Assert (@(Get-ChildItem (Join-Path $installDir 'releases')).Count -eq 2) 'only the newest releases are kept'

    Write-Host '=== install.ps1 again on a live installation'
    Assert ((Invoke-Script 'install.ps1' $installArgs) -eq 0) 'install.ps1 succeeds again'
    Assert ((Get-FileHash $envFile).Hash -eq $envHash) '.env is unchanged'
    Assert ((Get-RunningVersion) -eq '') 'the gateway is still running'

    Write-Host '=== install-ops.ps1'
    $opsArgs = @('-InstallDir', $installDir, '-ServiceName', $service)
    Assert ((Invoke-Script 'install-ops.ps1' $opsArgs) -eq 0) 'install-ops.ps1 succeeds'
    $opsDir = Join-Path $installDir 'ops'
    $opsEnv = Join-Path $opsDir 'ops.env'
    foreach ($dir in $opsDir, (Join-Path $installDir 'backups')) {
        $readers = (Get-Acl $dir).Access.IdentityReference.Value
        Assert (-not ($readers -match "Users$|Everyone|$service")) "neither users nor the gateway can read $(Split-Path $dir -Leaf)\"
    }
    $mailDir = Join-Path $work 'mail'
    New-Item -ItemType Directory -Path $mailDir | Out-Null
    $smtpExe = Join-Path $work 'fake-smtp.exe'
    Build-Go (Join-Path $PSScriptRoot 'fake-smtp.go') $smtpExe ''
    $smtp = Start-Process $smtpExe -ArgumentList "`"$mailDir`"" -NoNewWindow -PassThru
    $certificate = Join-Path $mailDir 'ca.crt'
    while (-not (Test-Path $certificate)) { Start-Sleep -Milliseconds 200 }
    $copyDir = Join-Path $work 'copies'
    New-Item -ItemType Directory -Path $copyDir | Out-Null
    Set-Setting $opsEnv @('ALERT_EMAIL=owner@example.com', 'SMTP_SERVER=localhost', 'SMTP_ACCOUNT=alerts@example.com',
        'SMTP_PASSWORD="p@ss #1"', "BACKUP_COPY_DIR=$copyDir", 'DISK_ALERT_PERCENT=100')
    Assert ((Invoke-Script 'install-ops.ps1' $opsArgs) -eq 0) 'install-ops.ps1 succeeds again'
    Assert ((Get-Content $opsEnv -Raw) -match 'owner@example.com') 'ops.env is kept'

    Write-Host '=== scheduled tasks'
    $statusFile = Join-Path $opsDir 'backup-status.json'
    $stateFile = Join-Path $opsDir 'monitor-state.json'
    foreach ($run in @{ Task = 'backup'; File = $statusFile }, @{ Task = 'monitor'; File = $stateFile }) {
        Start-ScheduledTask "$service-$($run.Task)"
        foreach ($attempt in 1..60) {
            if (Test-Path $run.File) { break }
            Start-Sleep -Seconds 2
        }
        Get-Content (Join-Path $opsDir "$($run.Task).log") | Out-Host
        Assert (Test-Path $run.File) "the $($run.Task) task works as SYSTEM"
    }
    Disable-ScheduledTask "$service-monitor" | Out-Null
    Assert ((Get-Content $statusFile -Raw | ConvertFrom-Json).error -eq '') 'the scheduled backup succeeded'
    Assert (@((Get-Content $stateFile -Raw | ConvertFrom-Json).problems).Count -eq 0) 'the scheduled check found no problem'
    $name = Split-Path (Get-NewestBackup) -Leaf
    Assert (Test-Path (Join-Path $copyDir $name)) 'the backup was copied to the second folder'

    Write-Host '=== alerts'
    Assert ((Invoke-Monitor @('-Test')) -ne 0) 'a mail server with an unknown certificate is refused'
    Import-Certificate $certificate -CertStoreLocation Cert:\LocalMachine\Root | Out-Null
    Assert ((Invoke-Monitor @('-Test')) -eq 0) 'the test email is sent on port 465'
    Assert ("$(Receive-Mail)" -match '^\[Talking Hub\] Test alert') 'the test email arrives'
    Set-Setting $opsEnv @('SMTP_PORT=2587')
    Assert ((Invoke-Monitor) -eq 0) 'monitor.ps1 succeeds'
    Assert (@(Receive-Mail).Count -eq 0) 'no email while all is well'
    Stop-Service $service
    Invoke-Monitor | Out-Null
    $mail = @(Receive-Mail)
    Assert ($mail.Count -eq 1 -and $mail[0] -match 'service: stopped') 'an alert is sent with STARTTLS when the gateway is down'
    Invoke-Monitor | Out-Null
    Assert (@(Receive-Mail).Count -eq 0) 'the same alert is not repeated at once'
    Rename-Item $copyDir 'copies-away'
    Assert ((Invoke-Backup) -ne 0) 'a backup that cannot be copied fails'
    Invoke-Monitor | Out-Null
    Assert ("$(Receive-Mail)" -match 'not copied') 'a second problem is reported while the first lasts'
    Rename-Item (Join-Path $work 'copies-away') 'copies'
    Start-Service $service
    foreach ($attempt in 1..30) {
        try { Get-RunningVersion | Out-Null; break } catch { Start-Sleep -Seconds 2 }
    }
    Assert ((Invoke-Backup) -eq 0) 'the next backup succeeds'
    Invoke-Monitor | Out-Null
    Assert ("$(Receive-Mail)" -match 'Service recovered') 'the recovery is reported'

    Write-Host '=== backup and restore: SQLite'
    $old = Join-Path $installDir 'backups\talkinghub-2020-01-01_030000.db.gz'
    'old' | Set-Content $old
    (Get-Item $old).LastWriteTime = '2020-01-01'
    $bad = Join-Path $work 'bad.db.gz'
    Set-Content $bad 'not a backup'
    $before = (Get-Process new-api).Id
    Assert ((Invoke-Script 'restore.ps1' @('-InstallDir', $installDir, '-ServiceName', $service, '-Force', '-File', $bad)) -ne 0) `
        'a damaged backup is refused'
    Assert ((Get-Process new-api).Id -eq $before) 'the gateway was not stopped for it'
    Test-BackupAndRestore 'SQLite' '.db.gz'
    Assert (-not (Test-Path $old)) 'old backups are deleted'

    Write-Host '=== backup and restore: PostgreSQL'
    $postgres = Get-Service 'postgresql*' | Select-Object -First 1
    Set-Service $postgres.Name -StartupType Manual
    Start-Service $postgres.Name
    $env:PGPASSWORD = 'root'
    $psql = Join-Path $env:PGBIN 'psql.exe'
    & $psql --version | Out-Host
    foreach ($sql in "CREATE ROLE hub LOGIN PASSWORD 'p@ss:w/rd'", 'CREATE DATABASE talkinghub OWNER hub') {
        & $psql -h 127.0.0.1 -U postgres -v ON_ERROR_STOP=1 -c $sql | Out-Host
        if ($LASTEXITCODE -ne 0) { throw 'psql failed' }
    }
    Use-Database 'postgresql://hub:p%40ss%3Aw%2Frd@127.0.0.1:5432/talkinghub?sslmode=disable'
    Test-BackupAndRestore 'PostgreSQL' '.dump'

    Write-Host '=== backup and restore: MySQL'
    $mysqlBin = Split-Path (Get-ChildItem "$env:ProgramFiles\MySQL\*\bin\mysqld.exe" | Select-Object -First 1).FullName
    & "$mysqlBin\mysqld.exe" --version | Out-Host
    $mysqlData = Join-Path $work 'mysql'
    & "$mysqlBin\mysqld.exe" --no-defaults --initialize-insecure "--datadir=$mysqlData"
    if ($LASTEXITCODE -ne 0) { throw 'mysqld --initialize-insecure failed' }
    $mysqld = Start-Process "$mysqlBin\mysqld.exe" -NoNewWindow -PassThru `
        -ArgumentList '--no-defaults', "`"--datadir=$mysqlData`"", '--port=3307', '--mysqlx=OFF', '--console'
    $sql = "CREATE DATABASE talkinghub CHARACTER SET utf8mb4; CREATE USER 'hub'@'%' IDENTIFIED BY 'p@ss:w)rd'; GRANT ALL ON talkinghub.* TO 'hub'@'%'"
    foreach ($attempt in 1..30) {
        & "$mysqlBin\mysql.exe" --no-defaults --host=127.0.0.1 --port=3307 --user=root --execute="SELECT 1" | Out-Null
        if ($LASTEXITCODE -eq 0) { break }
        Start-Sleep -Seconds 2
    }
    & "$mysqlBin\mysql.exe" --no-defaults --host=127.0.0.1 --port=3307 --user=root "--execute=$sql"
    if ($LASTEXITCODE -ne 0) { throw 'mysql failed' }
    Use-Database 'hub:p@ss:w)rd@tcp(127.0.0.1:3307)/talkinghub?parseTime=true'
    Test-BackupAndRestore 'MySQL' '.sql.gz'
    Write-Host 'All Windows deployment tests passed.'
} catch {
    Write-Host "$_"
    Get-ChildItem (Join-Path $installDir 'logs') -File -ErrorAction SilentlyContinue | ForEach-Object {
        Write-Host "--- $($_.Name)"
        Get-Content $_.FullName -Tail 40 | Out-Host
    }
    exit 1
} finally {
    foreach ($process in $smtp, $mysqld) {
        if ($process) { Stop-Process -Id $process.Id -Force -ErrorAction SilentlyContinue }
    }
    foreach ($task in 'backup', 'monitor') {
        Unregister-ScheduledTask "$service-$task" -Confirm:$false -ErrorAction SilentlyContinue
    }
    if (Get-Service $service -ErrorAction SilentlyContinue) {
        Stop-Service $service -Force -ErrorAction SilentlyContinue
        & sc.exe delete $service | Out-Host
    }
}
