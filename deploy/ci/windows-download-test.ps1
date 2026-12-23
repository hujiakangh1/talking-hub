# Tests deploy/windows/download.ps1 against a local stand-in for the GitHub API.
# Used by .github/workflows/deploy-check.yml.
$ErrorActionPreference = 'Stop'
$ProgressPreference = 'SilentlyContinue'

$script = Join-Path $PSScriptRoot '../windows/download.ps1'
$shell = (Get-Process -Id $PID).Path
$work = Join-Path ([IO.Path]::GetTempPath()) "download-test-$PID"
New-Item -ItemType Directory -Path $work | Out-Null
$output = Join-Path (Join-Path $work 'build') 'new-api.exe'
$api = 'http://localhost:3998'

function Assert($Condition, [string]$Message) {
    if (-not $Condition) { throw "FAILED: $Message" }
    Write-Host "ok: $Message"
}

'the exe' | Set-Content (Join-Path $work 'new-api.exe') -Encoding ascii
$zip = Join-Path $work 'artifact.zip'
Compress-Archive (Join-Path $work 'new-api.exe') $zip
$digest = 'sha256:' + (Get-FileHash $zip -Algorithm SHA256).Hash.ToLowerInvariant()

# The commit chooses the scenario. "good" is listed on the third request only.
$server = Start-Job -ArgumentList $api, $zip, $digest -ScriptBlock {
    param($api, $zip, $digest)
    $storage = 'http://localhost:3997'
    $listener = New-Object Net.HttpListener
    $listener.Prefixes.Add("$api/")
    $listener.Prefixes.Add("$storage/")
    $listener.Start()
    $polls = 0
    while ($true) {
        $context = $listener.GetContext()
        $path = $context.Request.Url.AbsolutePath
        $query = $context.Request.Url.Query
        $auth = $context.Request.Headers['Authorization']
        $response = $context.Response
        if ($path -eq '/quit') { $response.Close(); $listener.Stop(); return }
        $body = [byte[]]@()
        $json = $null
        if ($path -eq '/storage') {
            # Like the real storage host, which rejects a second credential.
            if ($auth) { $response.StatusCode = 400 } else { $body = [IO.File]::ReadAllBytes($zip) }
        } elseif ($auth -ne 'Bearer good-token') {
            $response.StatusCode = 401
        } elseif ($path -like '*/workflows/windows-build.yml/runs') {
            $run = @{ id = 1; status = 'completed'; conclusion = 'success'; html_url = 'run-url' }
            if ($query -notlike '*branch=main*' -or $query -notlike '*event=push*') { $response.StatusCode = 400 }
            if ($query -like '*head_sha=good*') {
                $polls++
                if ($polls -eq 1) { $run = $null }
                if ($polls -eq 2) { $run.status = 'in_progress'; $run.conclusion = $null }
            }
            if ($query -like '*head_sha=broken*') { $run.conclusion = 'failure' }
            if ($query -like '*head_sha=damaged*') { $run.id = 2 }
            if ($query -like '*head_sha=expired*') { $run.id = 3 }
            if ($query -like '*head_sha=never*') { $run = $null }
            $json = @{ workflow_runs = @($run | Where-Object { $_ }) }
        } elseif ($path -match '/runs/(\d)/artifacts$') {
            $claimed = if ($Matches[1] -eq '2') { 'sha256:00' } else { $digest }
            $json = @{ artifacts = @(@{ id = 7; name = 'new-api-windows'; expired = ($Matches[1] -eq '3'); digest = $claimed }) }
        } elseif ($path -like '*/artifacts/7/zip') {
            $response.StatusCode = 302
            $response.RedirectLocation = "$storage/storage"
        } else {
            $response.StatusCode = 404
        }
        if ($json) {
            $response.ContentType = 'application/json'
            $body = [Text.Encoding]::UTF8.GetBytes((ConvertTo-Json $json -Depth 5))
        }
        $response.OutputStream.Write($body, 0, $body.Length)
        $response.Close()
    }
}

# Runs the script in its own process, like Jenkins; returns its exit code and text.
function Invoke-Download([string]$Commit, [int]$TimeoutMinutes = 1) {
    $ErrorActionPreference = 'Continue'
    $text = & $shell -NoProfile -ExecutionPolicy Bypass -File $script -Commit $Commit -Output $output `
        -ApiUrl $api -PollSeconds 1 -TimeoutMinutes $TimeoutMinutes 2>&1 | Out-String
    Write-Host $text
    # Error text is wrapped at the console width.
    return @{ Code = $LASTEXITCODE; Text = ($text -replace '\s+', ' ') }
}

try {
    for ($i = 0; $i -lt 60; $i++) {
        try { Invoke-WebRequest "$api/" -UseBasicParsing | Out-Null; break } catch {
            if ($_.Exception.Response) { break }
            Start-Sleep -Milliseconds 500
        }
    }
    $env:GITHUB_TOKEN = 'good-token'
    $result = Invoke-Download 'good'
    Assert ($result.Code -eq 0) 'waits for the build and downloads it'
    Assert ($result.Text -like '*not started*in_progress*completed*') 'reports the progress of the build'
    Assert ((Get-Content $output) -eq 'the exe') 'unpacks the exe'
    Assert (@(Get-ChildItem (Split-Path $output)).Count -eq 1) 'leaves no temporary files'

    $result = Invoke-Download 'damaged'
    Assert ($result.Code -ne 0 -and $result.Text -like '*damaged*') 'refuses a file with another checksum'
    Assert (-not (Test-Path $output)) 'does not leave an older exe to deploy'

    $result = Invoke-Download 'broken'
    Assert ($result.Code -ne 0 -and $result.Text -like '*run-url*') 'fails with a link when the build failed'
    $result = Invoke-Download 'expired'
    Assert ($result.Code -ne 0 -and $result.Text -like '*90 days*') 'says when the exe is no longer kept'
    $result = Invoke-Download 'never' 0
    Assert ($result.Code -ne 0 -and $result.Text -like '*did not finish*') 'stops waiting at the deadline'

    $env:GITHUB_TOKEN = 'wrong-token'
    $result = Invoke-Download 'good'
    Assert ($result.Code -ne 0 -and $result.Text -like '*HTTP 401*') 'fails at once when the token is refused'
    Write-Host 'All download tests passed.'
} finally {
    # A job blocked in GetContext cannot be stopped from outside.
    try { Invoke-WebRequest "$api/quit" -UseBasicParsing -TimeoutSec 10 | Out-Null } catch { Write-Host "quit: $_" }
    Wait-Job $server -Timeout 10 | Out-Null
    Receive-Job $server -ErrorAction Continue
    Remove-Item $work -Recurse -Force
}
# The last download failed on purpose; do not pass its exit code on.
exit 0
