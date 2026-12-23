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
    Write-Host 'All Windows deployment tests passed.'
} catch {
    Write-Host "$_"
    Get-ChildItem (Join-Path $installDir 'logs') -File -ErrorAction SilentlyContinue | ForEach-Object {
        Write-Host "--- $($_.Name)"
        Get-Content $_.FullName -Tail 40 | Out-Host
    }
    exit 1
} finally {
    if (Get-Service $service -ErrorAction SilentlyContinue) {
        Stop-Service $service -Force -ErrorAction SilentlyContinue
        & sc.exe delete $service | Out-Host
    }
}
