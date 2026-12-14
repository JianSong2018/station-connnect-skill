$StationDefaultConfigPath = Join-Path $env:LOCALAPPDATA 'station-connnect-skill\connection.json'

function Get-StationOpenSshCommand([string]$Name) {
    $systemPath = Join-Path $env:WINDIR "System32\OpenSSH\$Name.exe"
    if (Test-Path -LiteralPath $systemPath -PathType Leaf) { return $systemPath }
    return (Get-Command "$Name.exe" -CommandType Application -ErrorAction SilentlyContinue |
        Select-Object -First 1 -ExpandProperty Source)
}

function Get-StationConfig([string]$Path) {
    if (Test-Path -LiteralPath $Path -PathType Leaf) {
        return (Get-Content -LiteralPath $Path -Raw -Encoding UTF8 | ConvertFrom-Json)
    }
}

function Assert-StationEndpoint([string]$HostName, [string]$UserName, [int]$Port) {
    if ($HostName -notmatch '\A[A-Za-z0-9](?:[A-Za-z0-9.-]{0,251}[A-Za-z0-9])?\z') {
        throw 'Enter an IPv4 address or DNS name without a port.'
    }
    if ([string]::IsNullOrWhiteSpace($UserName) -or $UserName -match '["\x00-\x1f\x7f]') {
        throw 'Enter the SSH username assigned to you on the station.'
    }
    if ($Port -lt 1 -or $Port -gt 65535) { throw 'SSH port must be between 1 and 65535.' }
}

function Get-StationFingerprint([string]$KeyBlob) {
    $sha = [Security.Cryptography.SHA256]::Create()
    try {
        $digest = $sha.ComputeHash([Convert]::FromBase64String($KeyBlob))
        return ('SHA256:' + [Convert]::ToBase64String($digest).TrimEnd('='))
    } finally { $sha.Dispose() }
}

function Save-StationConfig([string]$Path, $Connection) {
    $absolute = [IO.Path]::GetFullPath($Path)
    $parent = [IO.Path]::GetDirectoryName($absolute)
    [void][IO.Directory]::CreateDirectory($parent)
    $temp = Join-Path $parent ([guid]::NewGuid().ToString('N') + '.tmp')
    try {
        [IO.File]::WriteAllText($temp, ($Connection | ConvertTo-Json), [Text.UTF8Encoding]::new($false))
        if ([IO.File]::Exists($absolute)) {
            [IO.File]::Replace($temp, $absolute, [System.Management.Automation.Language.NullString]::Value)
        } else {
            [IO.File]::Move($temp, $absolute)
        }
    } finally { [IO.File]::Delete($temp) }
}

function Assert-StationPinnedHost($Connection) {
    Assert-StationEndpoint $Connection.HostName $Connection.UserName $Connection.Port
    if ($Connection.HostKey -cnotmatch '\A(ssh-ed25519|ssh-rsa|ecdsa-sha2-nistp(?:256|384|521)) ([A-Za-z0-9+/=]+)\z') {
        throw 'The saved host key is missing or invalid. Re-run connection setup.'
    }
    if ((Get-StationFingerprint $Matches[2]) -cne $Connection.HostFingerprint) {
        throw 'The saved host key does not match its fingerprint. Re-run connection setup.'
    }
}

function Assert-StationUserContext {
    if (-not $env:LOCALAPPDATA -or $env:LOCALAPPDATA -match '[\\/]#!sandbox(?:\.|[\\/]|$)' -or
        [Environment]::UserName -match '^CodexSandbox') {
        throw '检测到受限用户目录。请从开始菜单打开自己的 Windows PowerShell，在该窗口运行同一条命令。'
    }
}

function Assert-StationDirectoryWritable([string]$Directory) {
    $probe = Join-Path $Directory ([guid]::NewGuid().ToString('N') + '.tmp')
    try {
        [void][IO.Directory]::CreateDirectory($Directory)
        $stream = [IO.File]::Open($probe, [IO.FileMode]::CreateNew, [IO.FileAccess]::Write, [IO.FileShare]::None)
        try { $stream.WriteByte(0) } finally { $stream.Dispose(); [IO.File]::Delete($probe) }
    } catch {
        throw "当前 Windows 用户无法写入 $Directory。$($_.Exception.GetBaseException().Message)"
    }
}

function Assert-StationInteractiveConsole {
    if (-not [Environment]::UserInteractive -or [Console]::IsInputRedirected) {
        throw '请从开始菜单打开 Windows PowerShell，在交互式窗口运行向导。'
    }
}

function Invoke-StationSsh {
    param($Connection, [string]$ScriptText, [switch]$PasswordEnrollment, [switch]$VerifyPersonalKey)

    Assert-StationPinnedHost $Connection
    if ($PasswordEnrollment) { Assert-StationInteractiveConsole }
    $ssh = Get-StationOpenSshCommand 'ssh'
    if (-not $ssh) { throw 'OpenSSH Client is unavailable. Run setup-station.ps1 first.' }
    $target = $Connection.HostName.ToLowerInvariant()
    $hostLabel = if ($Connection.Port -eq 22) { $target } else { "[$target]:$($Connection.Port)" }
    $hostFile = $null
    $sshConfig = $null
    $askPass = [Environment]::GetEnvironmentVariable('SSH_ASKPASS_REQUIRE', 'Process')
    try {
        $hostFile = [IO.Path]::GetTempFileName()
        $sshConfig = [IO.Path]::GetTempFileName()
        [IO.File]::WriteAllText($hostFile, "$hostLabel $($Connection.HostKey)`n", [Text.Encoding]::ASCII)
        $localHostPath = $hostFile.Replace('\','/')
        $options = @(
            "UserKnownHostsFile `"$localHostPath`""
            'GlobalKnownHostsFile none'
            'StrictHostKeyChecking yes'
            'UpdateHostKeys no'
            'ConnectTimeout 8'
            'ClearAllForwardings yes'
        )
        $sshArgs = @('-F', $sshConfig, '-T', '-p', [string]$Connection.Port, '-l', [string]$Connection.UserName)
        if ($PasswordEnrollment) {
            $options += @('BatchMode no','PreferredAuthentications password','PasswordAuthentication yes',
                'PubkeyAuthentication no','KbdInteractiveAuthentication no','NumberOfPasswordPrompts 1')
            $env:SSH_ASKPASS_REQUIRE = 'never'
        } else {
            if (-not (Test-Path -LiteralPath $Connection.IdentityFile -PathType Leaf)) {
                throw 'The specified private key file is unavailable. Re-run connection setup.'
            }
            $options += @('BatchMode yes','IdentitiesOnly yes','PreferredAuthentications publickey')
            if ($VerifyPersonalKey) { $options += 'CertificateFile none' }
            $sshArgs += @('-i', [string]$Connection.IdentityFile)
        }
        [IO.File]::WriteAllLines($sshConfig, $options, [Text.UTF8Encoding]::new($false))
        $prefix = "`$ErrorActionPreference='Stop'; `$ProgressPreference='SilentlyContinue'; [Console]::OutputEncoding=[Text.Encoding]::UTF8; `$OutputEncoding=[Text.Encoding]::UTF8;`n"
        $payload = [Convert]::ToBase64String([Text.Encoding]::Unicode.GetBytes($prefix + $ScriptText))
        $sshArgs += @($target,'powershell.exe','-NoLogo','-NoProfile','-NonInteractive','-EncodedCommand',$payload)
        & $ssh @sshArgs
        if ($LASTEXITCODE -ne 0) { throw "SSH or the remote command failed (exit $LASTEXITCODE)." }
    } finally {
        if ($PasswordEnrollment) { [Environment]::SetEnvironmentVariable('SSH_ASKPASS_REQUIRE', $askPass, 'Process') }
        if ($hostFile) { [IO.File]::Delete($hostFile) }
        if ($sshConfig) { [IO.File]::Delete($sshConfig) }
    }
}
