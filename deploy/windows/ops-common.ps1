# Shared by backup.ps1, restore.ps1 and monitor.ps1, which load it with ". ".
# They set $InstallDir first. Keep these files ASCII: Windows PowerShell 5.1
# reads scripts without a byte order mark in the local code page.
$ErrorActionPreference = 'Stop'
$ProgressPreference = 'SilentlyContinue'
[Net.ServicePointManager]::SecurityProtocol = [Net.SecurityProtocolType]::Tls12

$dataDir = Join-Path $InstallDir 'data'
$opsDir = Join-Path $InstallDir 'ops'
$backupDir = Join-Path $InstallDir 'backups'
$backupStatusFile = Join-Path $opsDir 'backup-status.json'

# NAME=value lines of a .env file, with the quoting and comments the gateway accepts.
function Read-EnvFile([string]$Path) {
    $values = @{}
    foreach ($line in Get-Content $Path -Encoding UTF8) {
        if ($line -notmatch '^\s*(?:export\s+)?(\w+)\s*=\s*(.*?)\s*$') { continue }
        $name = $Matches[1]
        $value = $Matches[2]
        if ($value -match '^"(.*?)"' -or $value -match "^'(.*?)'") {
            $value = $Matches[1]
        } else {
            $value = ($value -replace '(^|\s)#.*$', '').Trim()
        }
        $values[$name] = $value
    }
    return $values
}

# The gateway's own settings. Like in the gateway, a system environment
# variable wins over data\.env.
function Read-GatewaySettings {
    $values = Read-EnvFile (Join-Path $dataDir '.env')
    foreach ($name in 'SQL_DSN', 'LOG_SQL_DSN', 'SQLITE_PATH', 'REDIS_CONN_STRING', 'SYNC_FREQUENCY', 'HOST', 'PORT') {
        $system = [Environment]::GetEnvironmentVariable($name, 'Machine')
        if ($system) { $values[$name] = $system }
    }
    return $values
}

function Read-OpsSettings {
    $values = @{
        SMTP_PORT = '465'; SITE_NAME = 'Talking Hub'; ALERT_REPEAT_HOURS = '6'
        DISK_ALERT_PERCENT = '85'; BACKUP_KEEP_DAYS = '14'
    }
    $file = Read-EnvFile (Join-Path $opsDir 'ops.env')
    foreach ($name in $file.Keys) {
        if ($file[$name]) { $values[$name] = $file[$name] }
    }
    return $values
}

# Which database the gateway uses, by the rules of chooseDB in model/main.go.
function Get-GatewayDatabase($Gateway) {
    $dsn = $Gateway['SQL_DSN']
    if (-not $dsn -or $dsn.StartsWith('local')) {
        $path = $Gateway['SQLITE_PATH']
        if (-not $path) { $path = 'one-api.db' }
        $path = ($path -replace '^file:', '').Split('?')[0]
        return @{ Type = 'sqlite'; Extension = '.db.gz'; Path = [IO.Path]::Combine($dataDir, $path) }
    }
    if ($dsn -match '^postgres(ql)?://') {
        $uri = [Uri]$dsn
        $user, $password = $uri.UserInfo.Split([char[]]':', 2) | ForEach-Object { [Uri]::UnescapeDataString($_) }
        $sslMode = ''
        if ($uri.Query -match '[?&]sslmode=([^&]+)') { $sslMode = $Matches[1] }
        $port = $uri.Port
        if ($port -le 0) { $port = 5432 }
        return @{
            Type = 'postgres'; Extension = '.dump'; Host = $uri.Host; Port = $port; User = $user
            Password = $password; SslMode = $sslMode; Name = [Uri]::UnescapeDataString($uri.AbsolutePath.TrimStart('/'))
        }
    }
    # user:password@tcp(host:port)/name?options; the password may contain any character.
    if ($dsn -match '^([^:@]*)(?::(.*))?@tcp\(([^:)]+)(?::(\d+))?\)/([^?]+)') {
        $port = $Matches[4]
        if (-not $port) { $port = 3306 }
        return @{
            Type = 'mysql'; Extension = '.sql.gz'; User = $Matches[1]; Password = $Matches[2]
            Host = $Matches[3]; Port = $port; Name = $Matches[5]
        }
    }
    throw 'SQL_DSN is not a PostgreSQL URL or a MySQL address like user:password@tcp(host:port)/name.'
}

# Full path of a PostgreSQL or MySQL program.
function Find-DatabaseTool($Ops, [string]$Name) {
    if ($Ops['DB_TOOLS_DIR']) {
        $path = Join-Path $Ops['DB_TOOLS_DIR'] $Name
        if (Test-Path $path) { return $path }
        throw "$path does not exist. Check DB_TOOLS_DIR in ops.env."
    }
    $found = Get-ChildItem "$env:ProgramFiles\PostgreSQL\*\bin\$Name", "$env:ProgramFiles\MySQL\*\bin\$Name",
        "$env:ProgramFiles\MariaDB*\bin\$Name" -ErrorAction SilentlyContinue |
        Sort-Object { $_.VersionInfo.FileVersionRaw } -Descending | Select-Object -First 1
    if (-not $found) { throw "$Name was not found. Set DB_TOOLS_DIR in ops.env to its folder." }
    return $found.FullName
}

# Runs a program, prints its output and fails when it fails.
function Invoke-Native([string]$Command, [string[]]$Arguments) {
    # With 'Stop', PowerShell 5.1 treats any line on stderr as an error.
    $ErrorActionPreference = 'Continue'
    $output = & $Command @Arguments 2>&1 | ForEach-Object { "$_" }
    $code = $LASTEXITCODE
    $output | Out-Host
    if ($code -ne 0) {
        throw "$(Split-Path $Command -Leaf) failed with exit code ${code}: $(($output | Select-Object -Last 5) -join ' ')"
    }
}

# Passwords go to the database programs in the environment, where other users
# cannot see them, instead of the command line.
function Set-DatabaseEnvironment($Database) {
    if ($Database.Type -eq 'postgres') {
        $env:PGHOST = $Database.Host
        $env:PGPORT = $Database.Port
        $env:PGUSER = $Database.User
        $env:PGPASSWORD = $Database.Password
        $env:PGSSLMODE = $Database.SslMode
    } elseif ($Database.Type -eq 'mysql') {
        $env:MYSQL_PWD = $Database.Password
    }
}

function Compress-File([string]$Source, [string]$Target) {
    $in = [IO.File]::OpenRead($Source)
    try {
        $out = New-Object IO.Compression.GZipStream([IO.File]::Create($Target), [IO.Compression.CompressionMode]::Compress)
        try { $in.CopyTo($out) } finally { $out.Dispose() }
    } finally { $in.Dispose() }
}

function Expand-File([string]$Source, [string]$Target) {
    $in = New-Object IO.Compression.GZipStream([IO.File]::OpenRead($Source), [IO.Compression.CompressionMode]::Decompress)
    try {
        $out = [IO.File]::Create($Target)
        try { $in.CopyTo($out) } finally { $out.Dispose() }
    } finally { $in.Dispose() }
}

# Uses the SQLite library that is part of Windows.
if (-not ('TalkingHub.Sqlite' -as [type])) {
    Add-Type -TypeDefinition @'
using System;
using System.Runtime.InteropServices;
using System.Text;
namespace TalkingHub {
    public static class Sqlite {
        const string Lib = "winsqlite3.dll";
        const int Busy = 5, Locked = 6, Row = 100, Done = 101;
        const int ReadWrite = 2, Create = 4;
        [DllImport(Lib)] static extern int sqlite3_open_v2(byte[] name, out IntPtr db, int flags, IntPtr vfs);
        [DllImport(Lib)] static extern int sqlite3_close(IntPtr db);
        [DllImport(Lib)] static extern int sqlite3_busy_timeout(IntPtr db, int ms);
        [DllImport(Lib)] static extern IntPtr sqlite3_errmsg(IntPtr db);
        [DllImport(Lib)] static extern IntPtr sqlite3_backup_init(IntPtr to, byte[] toName, IntPtr from, byte[] fromName);
        [DllImport(Lib)] static extern int sqlite3_backup_step(IntPtr backup, int pages);
        [DllImport(Lib)] static extern int sqlite3_backup_finish(IntPtr backup);
        [DllImport(Lib)] static extern int sqlite3_prepare_v2(IntPtr db, byte[] sql, int length, out IntPtr query, IntPtr tail);
        [DllImport(Lib)] static extern int sqlite3_step(IntPtr query);
        [DllImport(Lib)] static extern IntPtr sqlite3_column_text(IntPtr query, int column);
        [DllImport(Lib)] static extern int sqlite3_finalize(IntPtr query);

        static byte[] Text(string value) { return Encoding.UTF8.GetBytes(value + "\0"); }

        static Exception Error(IntPtr db, string action) {
            return new Exception("SQLite could not " + action + ": " + Marshal.PtrToStringAnsi(sqlite3_errmsg(db)));
        }

        static IntPtr Open(string path, int flags) {
            IntPtr db;
            if (sqlite3_open_v2(Text(path), out db, flags, IntPtr.Zero) != 0) {
                Exception error = Error(db, "open " + path);
                sqlite3_close(db);
                throw error;
            }
            sqlite3_busy_timeout(db, 30000);
            return db;
        }

        // Copies a database that may be in use, as of one moment.
        public static void Backup(string source, string target) {
            IntPtr from = Open(source, ReadWrite), to = IntPtr.Zero;
            try {
                to = Open(target, ReadWrite | Create);
                IntPtr backup = sqlite3_backup_init(to, Text("main"), from, Text("main"));
                if (backup == IntPtr.Zero) throw Error(to, "start the backup");
                int result = Busy;
                for (int attempt = 0; attempt < 10 && (result == Busy || result == Locked); attempt++)
                    result = sqlite3_backup_step(backup, -1);
                sqlite3_backup_finish(backup);
                if (result != Done) throw Error(to, "copy the database (code " + result + ")");
            } finally {
                if (to != IntPtr.Zero) sqlite3_close(to);
                sqlite3_close(from);
            }
        }

        // First column of the first row.
        public static string Query(string path, string sql) {
            IntPtr db = Open(path, ReadWrite), query = IntPtr.Zero;
            try {
                if (sqlite3_prepare_v2(db, Text(sql), -1, out query, IntPtr.Zero) != 0) throw Error(db, "run " + sql);
                if (sqlite3_step(query) != Row) throw Error(db, "run " + sql);
                return Marshal.PtrToStringAnsi(sqlite3_column_text(query, 0));
            } finally {
                sqlite3_finalize(query);
                sqlite3_close(db);
            }
        }
    }
}
'@
}

# Fails unless the file can be read in full. $Expanded is where a compressed
# backup is unpacked; it is left there for the caller.
function Test-Backup($Ops, $Database, [string]$File, [string]$Expanded) {
    if ($Database.Type -eq 'postgres') {
        Invoke-Native (Find-DatabaseTool $Ops 'pg_restore.exe') @('--file=NUL', $File)
        return
    }
    Expand-File $File $Expanded
    if ($Database.Type -eq 'mysql') {
        if ("$(Get-Content $Expanded -Tail 1)" -notmatch 'Dump completed') { throw "$File is incomplete." }
        return
    }
    $check = [TalkingHub.Sqlite]::Query($Expanded, 'PRAGMA integrity_check')
    if ($check -ne 'ok') { throw "$File is damaged: $check" }
    [TalkingHub.Sqlite]::Query($Expanded, 'SELECT count(*) FROM users') | Out-Null
}

function Test-GatewayUrl([string]$BaseUrl) {
    try {
        $status = Invoke-RestMethod -Uri "$($BaseUrl.TrimEnd('/'))/api/status" -TimeoutSec 10
        if ($status.success) { return '' }
        return 'the answer was not a gateway status'
    } catch {
        return $_.Exception.Message
    }
}

function Get-LocalGatewayUrl($Gateway) {
    $address = $Gateway['HOST']
    if (-not $address -or $address -eq '0.0.0.0') { $address = '127.0.0.1' }
    $port = $Gateway['PORT']
    if (-not $port) { $port = '3000' }
    return "http://${address}:$port"
}
