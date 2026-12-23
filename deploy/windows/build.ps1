# Builds the frontend and the gateway into one Windows exe.
#   .\deploy\windows\build.ps1 -Output build\new-api.exe
# Needs Git, Bun and Go on PATH. GitHub runs it for every commit on main.
param(
    [Parameter(Mandatory = $true)][string]$Output
)
$ErrorActionPreference = 'Stop'

function Invoke-Native([string]$Command, [string[]]$Arguments) {
    & $Command @Arguments
    if ($LASTEXITCODE -ne 0) { throw "$Command $($Arguments[0]) failed with exit code $LASTEXITCODE" }
}

$repo = (Resolve-Path (Join-Path $PSScriptRoot '..\..')).Path
$Output = $ExecutionContext.SessionState.Path.GetUnresolvedProviderPathFromPSPath($Output)

Push-Location $repo
try {
    # Commit date and short hash, for example 20261222-1a4e281.
    $version = Invoke-Native 'git' @('show', '-s', '--date=format:%Y%m%d', '--format=%cd-%h', 'HEAD')
    Write-Host "Building version $version"

    $env:DISABLE_ESLINT_PLUGIN = 'true'
    $env:VITE_REACT_APP_VERSION = $version
    $env:CI = ''
    Push-Location 'web'
    try {
        Invoke-Native 'bun' @('install', '--frozen-lockfile')
        Invoke-Native 'bun' @('run', 'build')
    } finally {
        Pop-Location
    }

    $env:CGO_ENABLED = '0'
    $env:GOWORK = 'off'
    Invoke-Native 'go' @('mod', 'download')
    $moejs = Invoke-Native 'go' @('list', '-m', '-f', '{{.Dir}}', 'github.com/MoeForge/moejs')
    Invoke-Native 'go' @('build', "-pgo=$moejs\default.pgo",
        '-ldflags', "-s -w -X github.com/QuantumNous/new-api/common.Version=$version",
        '-o', $Output, '.')
    Write-Host "Built $Output"
} finally {
    Pop-Location
}
