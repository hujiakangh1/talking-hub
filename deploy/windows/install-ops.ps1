# Sets up daily database backups and email alerts for the gateway that
# install.ps1 installed. Run in an elevated PowerShell; run it again to update
# the scripts. It keeps ops.env and the backups.
#   .\deploy\windows\install-ops.ps1
param(
    [string]$InstallDir = 'C:\talking-hub',
    [string]$ServiceName = 'talking-hub',
    # Server time, HH:mm.
    [string]$BackupTime = '03:00'
)
$ErrorActionPreference = 'Stop'

$principal = [Security.Principal.WindowsPrincipal][Security.Principal.WindowsIdentity]::GetCurrent()
if (-not $principal.IsInRole([Security.Principal.WindowsBuiltInRole]::Administrator)) {
    throw 'Run this script in an elevated PowerShell (Run as administrator).'
}
if (-not (Test-Path (Join-Path $InstallDir 'data\.env'))) {
    throw "$InstallDir\data\.env does not exist. Run deploy\windows\install.ps1 first."
}

$opsDir = Join-Path $InstallDir 'ops'
foreach ($dir in $opsDir, (Join-Path $InstallDir 'backups')) {
    New-Item -ItemType Directory -Path $dir -Force | Out-Null
    # Only SYSTEM and Administrators. Not the gateway's account: the scripts run
    # as SYSTEM, and a break-in through the gateway must not reach the backups.
    & icacls.exe $dir '/inheritance:r' '/grant:r' '*S-1-5-18:(OI)(CI)F' '*S-1-5-32-544:(OI)(CI)F' '/Q' | Out-Host
    if ($LASTEXITCODE -ne 0) { throw "icacls failed for $dir" }
}
foreach ($name in 'ops-common.ps1', 'backup.ps1', 'restore.ps1', 'monitor.ps1') {
    Copy-Item (Join-Path $PSScriptRoot $name) $opsDir -Force
}
$settings = Join-Path $opsDir 'ops.env'
if (-not (Test-Path $settings)) {
    Copy-Item (Join-Path $PSScriptRoot 'ops.env.example') $settings
}

$system = New-ScheduledTaskPrincipal -UserId 'S-1-5-18' -LogonType ServiceAccount -RunLevel Highest
$tasks = @(
    @{
        Name = 'backup'; Arguments = ''; Limit = New-TimeSpan -Hours 6
        Trigger = New-ScheduledTaskTrigger -Daily -At $BackupTime
    }
    @{
        Name = 'monitor'; Arguments = " -ServiceName '$ServiceName'"; Limit = New-TimeSpan -Minutes 15
        Trigger = New-ScheduledTaskTrigger -Once -At (Get-Date).Date -RepetitionInterval (New-TimeSpan -Minutes 5)
    }
)
foreach ($task in $tasks) {
    $script = Join-Path $opsDir "$($task.Name).ps1"
    $log = Join-Path $opsDir "$($task.Name).log"
    $command = "Get-Date; & '$script' -InstallDir '$InstallDir'$($task.Arguments) *>&1 | Out-String -Width 300"
    $action = New-ScheduledTaskAction -Execute "$PSHOME\powershell.exe" -Argument (
        "-NoProfile -NonInteractive -ExecutionPolicy Bypass -Command `"& { $command } *>> '$log'`"")
    $options = New-ScheduledTaskSettingsSet -StartWhenAvailable -MultipleInstances IgnoreNew -ExecutionTimeLimit $task.Limit
    Register-ScheduledTask -TaskName "$ServiceName-$($task.Name)" -Action $action -Trigger $task.Trigger `
        -Principal $system -Settings $options -Force | Out-Null
}
Write-Host "Backups run daily at $BackupTime and checks every 5 minutes. Fill in $settings."
