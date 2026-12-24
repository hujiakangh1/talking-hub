# Emails ALERT_EMAIL when the gateway, its backups or the disk have a problem.
#   C:\talking-hub\ops\monitor.ps1          check once
#   C:\talking-hub\ops\monitor.ps1 -Test    send a test email
# Runs every 5 minutes from the task that install-ops.ps1 creates. An alert goes
# out for each new problem, again every ALERT_REPEAT_HOURS while one lasts, and
# once when all are solved. Mail is sent straight from this server, so it still
# arrives when the gateway is down. It cannot report that the server is down.
param(
    [string]$InstallDir = (Split-Path $PSScriptRoot),
    [string]$ServiceName = 'talking-hub',
    # How long the gateway may be away, so that a deployment raises no alert.
    [int]$GraceSeconds = 120,
    [switch]$Test
)
. (Join-Path $PSScriptRoot 'ops-common.ps1')

function Send-Mail($Ops, [string]$Subject, [string]$Body) {
    foreach ($name in 'ALERT_EMAIL', 'SMTP_SERVER') {
        if (-not $Ops[$name]) { throw "Set $name in ops.env." }
    }
    $from = $Ops['SMTP_FROM']
    if (-not $from) { $from = $Ops['SMTP_ACCOUNT'] }
    $sender = New-Object Net.Mail.MailAddress($from)
    $server = $Ops['SMTP_SERVER']
    $port = [int]$Ops['SMTP_PORT']
    $utf8 = [Text.Encoding]::UTF8

    # .NET's SmtpClient cannot use port 465, which many providers require.
    $client = New-Object Net.Sockets.TcpClient
    $smtp = @{ Stream = $null; Reader = $null }
    function Use-Stream($Stream) {
        $Stream.ReadTimeout = 30000
        $Stream.WriteTimeout = 30000
        $smtp.Stream = $Stream
        $smtp.Reader = New-Object IO.StreamReader($Stream, $utf8)
    }
    # Starts TLS and checks the server's certificate, but not whether it was
    # revoked: that needs one more server to be reachable.
    function Start-Tls {
        $tls = New-Object Net.Security.SslStream($smtp.Stream, $false)
        $tls.AuthenticateAsClient($server, $null, [Security.Authentication.SslProtocols]::Tls12, $false)
        Use-Stream $tls
    }
    # Sends a line, if any, and returns the reply. $Step names it in errors,
    # because the line itself may be a password.
    function Send-Command([string]$Line, [string]$Expected, [string]$Step) {
        if ($Line) {
            $bytes = $utf8.GetBytes("$Line`r`n")
            $smtp.Stream.Write($bytes, 0, $bytes.Length)
            $smtp.Stream.Flush()
        }
        $reply = @()
        do {
            $answer = $smtp.Reader.ReadLine()
            if ($null -eq $answer) { throw "The mail server closed the connection ($Step)." }
            $reply += $answer
        } while ($answer -match '^\d{3}-')
        if ($answer -notmatch "^$Expected") { throw "The mail server refused ${Step}: $($reply -join ' ')" }
        return $reply
    }
    try {
        $client.ReceiveTimeout = 30000
        $client.SendTimeout = 30000
        $client.Connect($server, $port)
        Use-Stream $client.GetStream()
        $hello = "EHLO $([Environment]::MachineName)"
        if ($port -eq 465) { Start-Tls }
        Send-Command '' '220' 'the connection' | Out-Null
        $features = Send-Command $hello '250' 'EHLO'
        if ($port -ne 465 -and $features -match 'STARTTLS') {
            Send-Command 'STARTTLS' '220' 'STARTTLS' | Out-Null
            Start-Tls
            $features = Send-Command $hello '250' 'EHLO'
        }
        if ($Ops['SMTP_ACCOUNT']) {
            if ($smtp.Stream -isnot [Net.Security.SslStream]) {
                throw 'The mail server offers no encryption, so the password was not sent. Use port 465 or 587.'
            }
            if ($features -match 'AUTH.*\bLOGIN\b') {
                Send-Command 'AUTH LOGIN' '334' 'AUTH LOGIN' | Out-Null
                Send-Command ([Convert]::ToBase64String($utf8.GetBytes($Ops['SMTP_ACCOUNT']))) '334' 'the account' | Out-Null
                Send-Command ([Convert]::ToBase64String($utf8.GetBytes($Ops['SMTP_PASSWORD']))) '235' 'the password' | Out-Null
            } else {
                $plain = [Convert]::ToBase64String($utf8.GetBytes("`0$($Ops['SMTP_ACCOUNT'])`0$($Ops['SMTP_PASSWORD'])"))
                Send-Command "AUTH PLAIN $plain" '235' 'the password' | Out-Null
            }
        }
        Send-Command "MAIL FROM:<$($sender.Address)>" '250' 'the sender' | Out-Null
        Send-Command "RCPT TO:<$($Ops['ALERT_EMAIL'])>" '25' 'the recipient' | Out-Null
        Send-Command 'DATA' '354' 'DATA' | Out-Null
        $title = [Convert]::ToBase64String($utf8.GetBytes("[$($Ops['SITE_NAME'])] $Subject"))
        $message = @(
            "From: <$($sender.Address)>"
            "To: <$($Ops['ALERT_EMAIL'])>"
            "Subject: =?UTF-8?B?$title`?="
            "Date: $([DateTime]::UtcNow.ToString('ddd, dd MMM yyyy HH:mm:ss', [Globalization.CultureInfo]::InvariantCulture)) +0000"
            "Message-ID: <$([Guid]::NewGuid())@$($sender.Host)>"
            'MIME-Version: 1.0'
            'Content-Type: text/plain; charset=utf-8'
            'Content-Transfer-Encoding: base64'
            ''
            [Convert]::ToBase64String($utf8.GetBytes($Body), 'InsertLineBreaks')
            '.'
        ) -join "`r`n"
        Send-Command $message '250' 'the message' | Out-Null
    } finally {
        $client.Close()
    }
}

$ops = Read-OpsSettings
if ($Test) {
    Send-Mail $ops 'Test alert' 'monitor.ps1 can send alerts to this address.'
    Write-Host "Test email sent to $($ops['ALERT_EMAIL'])."
    exit 0
}

# Problems by name; the text may change between runs, the name does not.
$problems = [ordered]@{}

$url = Get-LocalGatewayUrl (Read-GatewaySettings)
$deadline = (Get-Date).AddSeconds($GraceSeconds)
while ($true) {
    $service = Get-Service $ServiceName -ErrorAction SilentlyContinue
    $gatewayProblem = Test-GatewayUrl $url
    $publicProblem = ''
    if (-not $gatewayProblem -and $ops['PUBLIC_URL']) { $publicProblem = Test-GatewayUrl $ops['PUBLIC_URL'] }
    if (-not ($gatewayProblem -or $publicProblem) -or (Get-Date) -ge $deadline) { break }
    Start-Sleep -Seconds 10
}
if ($gatewayProblem) {
    $state = 'missing'
    if ($service) { $state = "$($service.Status)".ToLower() }
    $problems['gateway'] = "The gateway does not answer at $url (service: $state): $gatewayProblem"
} elseif ($publicProblem) {
    $problems['public'] = "The gateway runs, but $($ops['PUBLIC_URL']) does not work: $publicProblem"
}

$backup = $null
if (Test-Path $backupStatusFile) { $backup = Get-Content $backupStatusFile -Raw | ConvertFrom-Json }
if ($backup -and $backup.error) { $problems['backup'] = "The last backup failed: $($backup.error)" }
if (-not $backup -or -not $backup.last_success) {
    $problems['backup-age'] = 'There is no backup yet.'
} else {
    # PowerShell 7 turns the text into a date by itself, 5.1 does not.
    $age = [DateTime]::UtcNow - ([DateTime]$backup.last_success).ToUniversalTime()
    if ($age.TotalHours -gt 26) {
        $problems['backup-age'] = 'The last good backup is {0:N0} hours old.' -f $age.TotalHours
    }
}

$folders = @($InstallDir)
if ($ops['BACKUP_COPY_DIR'] -match '^[A-Za-z]:') { $folders += $ops['BACKUP_COPY_DIR'] }
foreach ($root in $folders | ForEach-Object { [IO.Path]::GetPathRoot($_).ToUpper() } | Select-Object -Unique) {
    $drive = New-Object IO.DriveInfo($root)
    # A missing copy drive already makes the backup fail.
    if (-not $drive.IsReady) { continue }
    $used = 100 * (1 - $drive.AvailableFreeSpace / $drive.TotalSize)
    if ($used -ge [double]$ops['DISK_ALERT_PERCENT']) {
        $problems["disk $root"] = 'Disk {0} is {1:N0}% full, {2:N1} GB left.' -f $root, $used, ($drive.AvailableFreeSpace / 1GB)
    }
}

$stateFile = Join-Path $opsDir 'monitor-state.json'
$known = @()
$alertedAt = [DateTime]::MinValue
if (Test-Path $stateFile) {
    $saved = Get-Content $stateFile -Raw | ConvertFrom-Json
    $known = @($saved.problems)
    $alertedAt = ([DateTime]$saved.alerted_at).ToUniversalTime()
}
$now = [DateTime]::UtcNow
$text = $problems.Values -join "`r`n`r`n"
$new = @($problems.Keys | Where-Object { $_ -notin $known })
$repeat = $now -ge $alertedAt.AddHours([double]$ops['ALERT_REPEAT_HOURS'])
# If sending fails, the script stops here and the next run tries again.
if ($new.Count -gt 0 -or ($problems.Count -gt 0 -and $repeat)) {
    Send-Mail $ops 'Service problem' "$text`r`n`r`nServer: $([Environment]::MachineName)"
    $alertedAt = $now
} elseif ($problems.Count -eq 0 -and $known.Count -gt 0) {
    Send-Mail $ops 'Service recovered' "All checks pass again.`r`n`r`nServer: $([Environment]::MachineName)"
}
@{ problems = @($problems.Keys); alerted_at = $alertedAt.ToString('o') } | ConvertTo-Json |
    Set-Content $stateFile -Encoding UTF8
if ($problems.Count -gt 0) { Write-Host "PROBLEM: $text" } else { Write-Host 'healthy' }
