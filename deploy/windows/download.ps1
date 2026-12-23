# Waits until GitHub has built a commit of main and downloads the exe.
#   $env:GITHUB_TOKEN = '...'
#   .\deploy\windows\download.ps1 -Commit <full hash> -Output build\new-api.exe
# The token needs read access to Actions of the repository.
param(
    [Parameter(Mandatory = $true)][string]$Commit,
    [Parameter(Mandatory = $true)][string]$Output,
    [string]$Repository = 'hujiakangh1/talking-hub',
    [int]$TimeoutMinutes = 30,
    [int]$PollSeconds = 20,
    [string]$ApiUrl = 'https://api.github.com'
)
$ErrorActionPreference = 'Stop'
$ProgressPreference = 'SilentlyContinue'
[Net.ServicePointManager]::SecurityProtocol = [Net.SecurityProtocolType]::Tls12

if (-not $env:GITHUB_TOKEN) { throw 'GITHUB_TOKEN is not set.' }
$headers = @{
    Authorization          = "Bearer $env:GITHUB_TOKEN"
    Accept                 = 'application/vnd.github+json'
    'User-Agent'           = 'jenkins-deploy'
    'X-GitHub-Api-Version' = '2022-11-28'
}
$actions = "$ApiUrl/repos/$Repository/actions"

$deadline = (Get-Date).AddMinutes($TimeoutMinutes)
$lastState = ''
while ($true) {
    $state = 'not started'
    $run = $null
    try {
        # Only pushes to main: a pull request can never supply the exe.
        $runs = Invoke-RestMethod -Headers $headers -TimeoutSec 30 -Uri `
            "$actions/workflows/windows-build.yml/runs?head_sha=$Commit&branch=main&event=push&per_page=1"
        $run = $runs.workflow_runs | Select-Object -First 1
        if ($run) { $state = $run.status }
    } catch {
        $code = if ($_.Exception.Response) { [int]$_.Exception.Response.StatusCode } else { 0 }
        if ($code -in 401, 403, 404) {
            throw "GitHub refused the request (HTTP $code). Check that the token is valid, not expired, and can read Actions of $Repository."
        }
        $state = "unknown ($_)"
    }
    if ($state -ne $lastState) { Write-Host "GitHub build of ${Commit}: $state" }
    $lastState = $state
    if ($state -eq 'completed') { break }
    if ((Get-Date) -ge $deadline) { throw "GitHub did not finish building $Commit within $TimeoutMinutes minutes." }
    Start-Sleep -Seconds $PollSeconds
}
if ($run.conclusion -ne 'success') { throw "The GitHub build ended with '$($run.conclusion)': $($run.html_url)" }

$artifacts = Invoke-RestMethod -Headers $headers -TimeoutSec 30 -Uri "$actions/runs/$($run.id)/artifacts"
$artifact = $artifacts.artifacts | Where-Object { $_.name -eq 'new-api-windows' -and -not $_.expired } | Select-Object -First 1
if (-not $artifact) { throw "The build has no exe any more (kept for 90 days). Re-run it on GitHub: $($run.html_url)" }

$Output = $ExecutionContext.SessionState.Path.GetUnresolvedProviderPathFromPSPath($Output)
$directory = Split-Path $Output
New-Item -ItemType Directory -Path $directory -Force | Out-Null
$zip = "$Output.zip"
$unpacked = "$Output.unpacked"
Remove-Item $Output, $zip, $unpacked -Recurse -Force -ErrorAction SilentlyContinue

# GitHub redirects to a storage host; PowerShell does not send the token there.
Invoke-WebRequest -Headers $headers -UseBasicParsing -OutFile $zip -Uri "$actions/artifacts/$($artifact.id)/zip"
$hash = 'sha256:' + (Get-FileHash $zip -Algorithm SHA256).Hash.ToLowerInvariant()
if ($hash -ne $artifact.digest) {
    Remove-Item $zip -Force
    throw "The download is damaged: expected $($artifact.digest), got $hash."
}
Expand-Archive $zip $unpacked
Move-Item (Join-Path $unpacked 'new-api.exe') $Output
Remove-Item $zip, $unpacked -Recurse -Force
Write-Host "Downloaded the exe of $Commit to $Output"
