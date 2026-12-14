[CmdletBinding()]
param(
    [ValidateSet('Wizard','Status','InstallClient','PrepareKey','Connect','EnrollKey','Lab','VerifyLab')][string]$Mode = 'Wizard',
    [string]$HostName,
    [string]$UserName,
    [ValidateRange(1,65535)][int]$Port,
    [string]$IdentityFile,
    [string]$HostFingerprint,
    [string]$ConfigPath = (Join-Path $env:LOCALAPPDATA 'station-connnect-skill\connection.json'),
    [string]$LabProfile,
    [switch]$OpenWindow
)
$ErrorActionPreference = 'Stop'
. (Join-Path $PSScriptRoot 'station-common.ps1')
$defaultKey = Join-Path $env:USERPROFILE '.ssh\id_ed25519_station'

function Read-StationValue([string]$Label, [string]$Default) {
    $hint = if ($Default) { "$Label [$Default]" } else { $Label }
    $value = (Read-Host $hint).Trim()
    if ($value) { return $value }
    return $Default
}

function Install-StationClient {
    if (-not (Get-StationOpenSshCommand 'ssh')) {
        Write-Host '正在安装 Windows OpenSSH Client。Windows 可能要求管理员授权。'
        $installScript = @'
$ErrorActionPreference = 'Stop'
try {
    Add-WindowsCapability -Online -Name 'OpenSSH.Client~~~~0.0.1.0' | Out-Null
    exit 0
} catch {
    Write-Error $_ -ErrorAction Continue
    exit 1
}
'@
        $payload = [Convert]::ToBase64String([Text.Encoding]::Unicode.GetBytes($installScript))
        $adminRole = [Security.Principal.WindowsBuiltInRole]::Administrator
        $principal = [Security.Principal.WindowsPrincipal]::new([Security.Principal.WindowsIdentity]::GetCurrent())
        $start = @{
            FilePath = (Join-Path $env:WINDIR 'System32\WindowsPowerShell\v1.0\powershell.exe')
            ArgumentList = @('-NoProfile','-NonInteractive','-EncodedCommand',$payload)
            Wait = $true; PassThru = $true; WindowStyle = 'Hidden'
        }
        if (-not $principal.IsInRole($adminRole)) { $start.Verb = 'RunAs' }
        try { $child = Start-Process @start } catch {
            throw "无法启动安装。请完成 Windows 管理员授权，或请 IT 安装 OpenSSH Client。$($_.Exception.Message)"
        }
        if ($child.ExitCode -ne 0) {
            throw "OpenSSH Client 安装失败（退出码 $($child.ExitCode)）。可请 IT 检查 Windows 可选功能或更新源。"
        }
    }
    $ssh = Get-StationOpenSshCommand 'ssh'
    if (-not $ssh) { throw '安装后未找到 ssh.exe。请检查 Windows 可选功能，再运行向导。' }
    $version = & $ssh -V
    if ($LASTEXITCODE -ne 0) { throw 'ssh.exe 版本检查失败。' }
    if ($version) { Write-Host $version }
}

function Invoke-StationLabKeygen([string]$Keygen, [string]$Path, [switch]$ReadPublicKey) {
    # Pass a literal empty passphrase consistently in Windows PowerShell and PowerShell 7.
    $options = [Diagnostics.ProcessStartInfo]::new($Keygen)
    $options.Arguments = if ($ReadPublicKey) { "-y -P `"`" -f `"$Path`"" } else {
        "-q -t ed25519 -N `"`" -f `"$Path`" -C station-connnect-skill"
    }
    $options.UseShellExecute = $false
    $options.CreateNoWindow = $true
    $options.RedirectStandardInput = $true
    $options.RedirectStandardOutput = $true
    $options.RedirectStandardError = $true
    $process = [Diagnostics.Process]::Start($options)
    try {
        $process.StandardInput.Close()
        $errorTask = $process.StandardError.ReadToEndAsync()
        $output = $process.StandardOutput.ReadToEnd().Trim()
        $process.WaitForExit()
        $detail = $errorTask.GetAwaiter().GetResult().Trim()
        if ($process.ExitCode -ne 0) {
            $operation = if ($ReadPublicKey) { '读取本机工作站密钥' } else { '生成本机工作站密钥' }
            if (-not $detail) { $detail = '密钥工具未返回错误说明。请检查该路径的文件权限和安全软件拦截记录。' }
            throw "$operation 失败（退出码 $($process.ExitCode)）。`n文件路径：$Path`n工具提示：$detail"
        }
        if ($ReadPublicKey) { return $output }
    } finally { $process.Dispose() }
}

function New-StationKey([string]$Path, [switch]$Lab) {
    $publicPath = "$Path.pub"
    if ((Test-Path -LiteralPath $Path) -or (Test-Path -LiteralPath $publicPath)) {
        if ((Test-Path -LiteralPath $Path -PathType Leaf) -and (Test-Path -LiteralPath $publicPath -PathType Leaf)) {
            return $publicPath
        }
        throw "该位置已有部分密钥文件。请选择其他路径或核实已有文件。$Path"
    }
    $keygen = Get-StationOpenSshCommand 'ssh-keygen'
    if (-not $keygen) { throw '未找到 ssh-keygen.exe。请先安装 OpenSSH Client。' }
    [void][IO.Directory]::CreateDirectory([IO.Path]::GetDirectoryName($Path))
    if ($Lab) {
        Invoke-StationLabKeygen -Keygen $keygen -Path $Path
    } else {
        Write-Host '按 ssh-keygen 的提示在本地设置密钥口令。带口令的密钥用于批量连接前需加载到 ssh-agent。'
        & $keygen -q -t ed25519 -f $Path -C 'station-connnect-skill' | Out-Host
        if ($LASTEXITCODE -ne 0) { throw '密钥生成未完成。' }
    }
    if (-not (Test-Path -LiteralPath $publicPath -PathType Leaf)) {
        throw '密钥生成未完成。'
    }
    return $publicPath
}

function Get-VerifiedStationHostKey([string]$Target, [int]$SshPort, [string]$Fingerprint) {
    $keyscan = Get-StationOpenSshCommand 'ssh-keyscan'
    if (-not $keyscan) { throw '未找到 ssh-keyscan.exe。请检查 OpenSSH Client 安装。' }
    $ErrorActionPreference = 'Continue'
    $lines = & $keyscan -T 5 -p $SshPort -t 'ed25519,ecdsa,rsa' $Target 2>$null
    foreach ($line in $lines) {
        if ($line -match '^\S+ (ssh-ed25519|ssh-rsa|ecdsa-sha2-nistp(?:256|384|521)) ([A-Za-z0-9+/=]+)$') {
            $kind = $Matches[1]
            $keyBlob = $Matches[2]
            if ((Get-StationFingerprint $keyBlob) -ceq $Fingerprint) { return "$kind $keyBlob" }
        }
    }
    if (-not $lines) { throw '端口可达，但未收到 SSH 主机公钥。请核对端口和 sshd。' }
    throw '服务器当前提供的主机公钥与给定指纹不匹配。请从可信渠道重新核对工作站指纹。'
}

function Register-StationPersonalKey($Connection) {
    Assert-StationInteractiveConsole
    $keygen = Get-StationOpenSshCommand 'ssh-keygen'
    if (-not $keygen) { throw '未找到 ssh-keygen.exe。请检查 OpenSSH Client 安装。' }
    # Derive the public key from the selected private key so a stale .pub file cannot be enrolled.
    $public = @(& $keygen -y -f $Connection.IdentityFile)
    if ($LASTEXITCODE -ne 0) { throw '无法读取指定的个人密钥。请核对文件路径和密钥口令。' }
    if ($public.Count -ne 1 -or $public[0] -cnotmatch '\A((?:ssh-ed25519|ssh-rsa|ecdsa-sha2-nistp(?:256|384|521)) [A-Za-z0-9+/=]+)(?:[ \t].*)?\z') {
        throw '无法从指定的个人密钥获取公钥。请核对文件路径和密钥口令。'
    }
    $keyLine = $Matches[1]
    # Keep the encoded SSH command below the Windows default shell's command-line limit.
    $register = [IO.File]::ReadAllBytes((Join-Path $PSScriptRoot 'register-station-public-key.ps1'))
    $buffer = [IO.MemoryStream]::new()
    try {
        $compressor = [IO.Compression.GZipStream]::new($buffer, [IO.Compression.CompressionMode]::Compress, $true)
        try { $compressor.Write($register, 0, $register.Length) } finally { $compressor.Dispose() }
        $encodedRegister = [Convert]::ToBase64String($buffer.ToArray())
    } finally { $buffer.Dispose() }
    $remote = @"
`$bytes = [IO.MemoryStream]::new([Convert]::FromBase64String('$encodedRegister'))
`$gzip = [IO.Compression.GZipStream]::new(`$bytes, [IO.Compression.CompressionMode]::Decompress)
`$reader = [IO.StreamReader]::new(`$gzip)
try { `$body = `$reader.ReadToEnd() } finally { `$reader.Dispose() }
& ([scriptblock]::Create(`$body)) -PublicKey '$keyLine'
"@
    Write-Host '请在 SSH 的终端提示中输入一次工作站密码。'
    Invoke-StationSsh -Connection $Connection -ScriptText $remote -PasswordEnrollment
}

if ($Mode -eq 'EnrollKey') { Assert-StationInteractiveConsole }
$lab = $Mode -in @('Lab','VerifyLab')
if ($LabProfile -and -not $lab) { throw '请用 Lab 或 VerifyLab 加载实验室配置。' }
if ($lab -and -not $LabProfile) {
    $LabProfile = Join-Path (Split-Path $PSScriptRoot -Parent) 'presets\station-lab-connection.json'
}
if ($lab) { Assert-StationUserContext }
if ($OpenWindow) {
    if ($Mode -ne 'Lab' -or -not $LabProfile -or $HostName -or $UserName -or $Port -or $IdentityFile -or $HostFingerprint) {
        throw '请用 -Mode Lab 打开实验室工作站连接窗口。'
    }
    $profilePath = (Resolve-Path -LiteralPath $LabProfile.Trim('"')).Path
    $scriptPath = $PSCommandPath.Replace("'", "''")
    $profilePath = $profilePath.Replace("'", "''")
    $configFile = [IO.Path]::GetFullPath($ConfigPath).Replace("'", "''")
    $command = @"
`$ErrorActionPreference = 'Stop'
`$Host.UI.RawUI.WindowTitle = 'Station'
`$result = 0
try {
    & '$scriptPath' -Mode Lab -LabProfile '$profilePath' -ConfigPath '$configFile' | Format-List | Out-Host
    Write-Host '准备完成。请按上方提示继续。' -ForegroundColor Green
} catch {
    `$result = 1
    Write-Host ('连接未完成：' + `$_.Exception.Message) -ForegroundColor Red
    Write-Host '请把上面的错误文字发给 Codex。'
} finally {
    [void](Read-Host '按回车关闭窗口')
}
exit `$result
"@
    $payload = [Convert]::ToBase64String([Text.Encoding]::Unicode.GetBytes($command))
    $powershell = Join-Path $env:WINDIR 'System32\WindowsPowerShell\v1.0\powershell.exe'
    $terminal = Start-Process -FilePath $powershell -ArgumentList @('-NoLogo','-NoProfile','-ExecutionPolicy','RemoteSigned','-EncodedCommand',$payload) -WindowStyle Normal -PassThru
    [pscustomobject]@{ Window = 'Station'; ProcessId = $terminal.Id }
    # Keep the launching tool alive while the user completes the interactive window.
    $terminal.WaitForExit()
    if ($terminal.ExitCode -ne 0) {
        throw "Station 窗口未成功完成连接（退出码 $($terminal.ExitCode)）。请检查窗口显示的错误。"
    }
    return
}
if ($Mode -eq 'InstallClient') { Install-StationClient; return }
if ($Mode -eq 'PrepareKey') {
    $path = if ($IdentityFile) { [IO.Path]::GetFullPath($IdentityFile) } else { $defaultKey }
    $publicPath = New-StationKey $path
    [pscustomobject]@{ IdentityFile = $path; PublicKeyFile = $publicPath }
    return
}

$saved = Get-StationConfig $ConfigPath
if ($lab) {
    if (-not $LabProfile -or $HostName -or $UserName -or $Port -or $IdentityFile -or $HostFingerprint) {
        throw '请在向导中使用实验室提供的工作站连接配置。'
    }
    $profile = Get-StationConfig $LabProfile.Trim('"')
    if (-not $profile -or -not ($profile.HostName -is [string]) -or
        ($profile.Port -isnot [int] -and $profile.Port -isnot [long]) -or
        $profile.Port -lt 1 -or $profile.Port -gt 65535 -or $profile.HostFingerprint -isnot [string] -or
        $profile.HostFingerprint -cnotmatch '\ASHA256:[A-Za-z0-9+/]{43}\z') {
        throw '工作站连接配置无效。请重新取得实验室提供的配置。'
    }
    $HostName = $profile.HostName
    $Port = $profile.Port
    $HostFingerprint = $profile.HostFingerprint
    $UserName = 'dell'
    $legacyKey = Join-Path $env:USERPROFILE '.ssh\id_ed25519_station_dell'
    $matchingProfile = $saved -and $saved.HostName -ieq $HostName -and $saved.Port -eq $Port -and
        $saved.UserName -ieq 'dell' -and $saved.HostFingerprint -ceq $HostFingerprint
    $appKey = Join-Path $env:LOCALAPPDATA 'station-connnect-skill\keys\id_ed25519_station_dell'
    if ($matchingProfile -and $saved.IdentityFile) {
        $IdentityFile = $saved.IdentityFile
    } elseif (Test-Path -LiteralPath $appKey -PathType Leaf) {
        $IdentityFile = $appKey
    } elseif (Test-Path -LiteralPath $legacyKey -PathType Leaf -ErrorAction SilentlyContinue) {
        $IdentityFile = $legacyKey
    } else {
        $IdentityFile = $appKey
    }
    Assert-StationEndpoint $HostName $UserName $Port
    if ($Mode -eq 'Lab') {
        Assert-StationInteractiveConsole
        Install-StationClient
    }
    foreach ($tool in @('ssh','ssh-keygen','ssh-keyscan')) {
        if (-not (Get-StationOpenSshCommand $tool)) { throw "缺少 $tool，请在本机检查 Windows OpenSSH Client。" }
    }
    Write-Host "[1/4] Windows 用户 $([Environment]::UserName) 和 OpenSSH 检查通过。"

}
$presetFile = Join-Path (Split-Path $PSScriptRoot -Parent) 'presets\station-connnect-skill.json'
$preset = Get-StationConfig $presetFile
if (-not $HostName) { $HostName = if ($saved.HostName) { $saved.HostName } else { $preset.HostName } }
if (-not $Port) { $Port = if ($saved.Port) { $saved.Port } elseif ($preset.Port) { $preset.Port } else { 22 } }
if (-not $UserName) { $UserName = $saved.UserName }
if (-not $IdentityFile) {
    $IdentityFile = if ($saved.IdentityFile) { $saved.IdentityFile } else { $defaultKey }
}
if ($Mode -eq 'Status') {
    [pscustomobject]@{
        ClientFound = [bool](Get-StationOpenSshCommand 'ssh'); SavedProfile = [bool]$saved
        HostName = $HostName; UserName = $UserName; Port = $Port; IdentityFile = $IdentityFile
        IdentityExists = (Test-Path -LiteralPath $IdentityFile -PathType Leaf)
        HostFingerprint = $saved.HostFingerprint; NetworkHint = $preset.NetworkHint
    }
    return
}

if ($Mode -eq 'Wizard') {
    Install-StationClient
    if ($preset.NetworkHint) { Write-Host $preset.NetworkHint }
    $HostName = Read-StationValue '工作站当前 IPv4 地址或 DNS 名称' $HostName
    while (-not $UserName) {
        $UserName = Read-StationValue '你的工作站 SSH 用户名' ''
    }
    if ($saved.UserName -or $PSBoundParameters.ContainsKey('UserName')) {
        $UserName = Read-StationValue 'SSH 用户名' $UserName
    }
    $portEntry = Read-StationValue 'SSH 端口' ([string]$Port)
    while (-not [int]::TryParse($portEntry, [ref]$Port) -or $Port -lt 1 -or $Port -gt 65535) {
        $portEntry = Read-StationValue '请输入 1 到 65535 之间的端口' '22'
    }
}

Assert-StationEndpoint $HostName $UserName $Port
if (-not (Get-StationOpenSshCommand 'ssh')) { throw '请先运行 setup-station.ps1 -Mode InstallClient。' }
$client = [Net.Sockets.TcpClient]::new()
try {
    if (-not $client.ConnectAsync($HostName,$Port).Wait(6000)) { throw 'TCP 连接超时' }
} catch {
    throw "无法访问 ${HostName}:$Port。请检查目标地址、端口和内网连接。$($_.Exception.GetBaseException().Message)"
} finally { $client.Dispose() }

if ($Mode -eq 'Wizard') {
    $IdentityFile = Read-StationValue '自己在本机的 SSH 私钥完整路径' $IdentityFile
}
$IdentityFile = [IO.Path]::GetFullPath($IdentityFile.Trim('"'))

$sameEndpoint = $saved -and $saved.HostName -ieq $HostName -and $saved.Port -eq $Port
if (-not $HostFingerprint -and $sameEndpoint) { $HostFingerprint = $saved.HostFingerprint }
if ($Mode -eq 'Wizard') {
    $HostFingerprint = Read-StationValue '从可信渠道核对的 SSH 主机公钥 SHA256 指纹' $HostFingerprint
}
if ($HostFingerprint -cnotmatch '\ASHA256:[A-Za-z0-9+/]{43}\z') {
    throw '请输入从可信渠道确认的工作站 SHA256 主机公钥指纹。'
}
$hostKey = if (-not $lab -and $sameEndpoint -and $HostFingerprint -ceq $saved.HostFingerprint) {
    $saved.HostKey
} else { Get-VerifiedStationHostKey $HostName $Port $HostFingerprint }
$connection = [pscustomobject]@{
    HostName = $HostName; UserName = $UserName; Port = $Port
    IdentityFile = $IdentityFile; HostFingerprint = $HostFingerprint; HostKey = $hostKey
}
Assert-StationPinnedHost $connection
if ($lab) {
    Write-Host "[2/4] $HostName 端口 $Port 可达，工作站指纹匹配。"
    Assert-StationDirectoryWritable ([IO.Path]::GetDirectoryName([IO.Path]::GetFullPath($ConfigPath)))
    if ($Mode -eq 'Lab') { Assert-StationDirectoryWritable ([IO.Path]::GetDirectoryName($IdentityFile)) }
}
$existingKey = Test-Path -LiteralPath $IdentityFile -PathType Leaf
if (-not $existingKey) {
    if ($Mode -eq 'VerifyLab') {
        throw '未找到准备阶段的密钥。请用同一个 Windows 用户运行 Lab。'
    } elseif ($Mode -eq 'Lab') {
        if ($matchingProfile -and $saved.IdentityFile) {
            throw "已验证配置的密钥暂不可用。请检查原文件及权限，路径为 $IdentityFile"
        }
        New-StationKey -Path $IdentityFile -Lab | Out-Null
    } elseif ($Mode -in @('Wizard','EnrollKey') -and (Read-StationValue '私钥文件不存在。现在生成一对个人密钥？输入 Y 确认' 'Y') -ieq 'Y') {
        $publicPath = New-StationKey $IdentityFile
        Write-Host "个人公钥文件 `"$publicPath`""
    } else {
        throw '指定的私钥文件不存在。可在交互式 PowerShell 运行 setup-station.ps1 -Mode PrepareKey。'
    }
}
if ($Mode -eq 'Lab') {
    $keygen = Get-StationOpenSshCommand 'ssh-keygen'
    $public = Invoke-StationLabKeygen -Keygen $keygen -Path $IdentityFile -ReadPublicKey
    if ($public -cnotmatch '\A(ssh-ed25519) ([A-Za-z0-9+/=]+)(?:[ \t].*)?\z') {
        throw '现有密钥类型不符合实验室准备流程。已授权的旧版用户请直接运行 VerifyLab。'
    }
    $blob = $Matches[2]
    $label = [Environment]::MachineName -replace '[^A-Za-z0-9_.-]', '_'
    $line = "ssh-ed25519 $blob station-$label"
    Write-Host "[3/4] 密钥可用，电脑名 $label，公钥指纹 $(Get-StationFingerprint $blob)"
    Write-Host '以下为一整行公钥。仅复制这一行，通过向日葵在工作站上核对并追加。'
    Write-Host $line -ForegroundColor Cyan
    if ((Read-Host '输入 Y 复制这行公钥到剪贴板，直接回车跳过') -ieq 'Y') {
        try { Set-Clipboard -Value $line -ErrorAction Stop } catch { Write-Warning '剪贴板不可用，请手动复制上面一整行。' }
    }
    Write-Host '准备完成。已登记过的公钥无需重复添加。回到 Codex 说「验证工作站连接」。'
    return
}
if ($Mode -eq 'VerifyLab') {
    Write-Host '[3/4] 正在用本机密钥验证授权。'
    $probe = @'
[Environment]::MachineName
[Security.Principal.WindowsIdentity]::GetCurrent().Name
$directory = Get-Item -LiteralPath 'E:\' -ErrorAction Stop
[void]($directory.EnumerateFileSystemInfos() | Select-Object -First 1)
$directory.FullName
'@
    for ($attempt = 1; $attempt -le 2; $attempt++) {
        try {
            $identity = @(Invoke-StationSsh -Connection $connection -ScriptText $probe -VerifyPersonalKey)
        } catch {
            throw "第 $attempt 次验证失败。请核查本机密钥权限、向日葵中保存的公钥和工作盘访问权限，然后重试 VerifyLab。$($_.Exception.Message)"
        }
        if ($identity.Count -ne 3 -or $identity[0] -ine 'DESKTOP-BORI7PQ' -or
            $identity[1] -ine 'DESKTOP-BORI7PQ\dell' -or $identity[2] -ine 'E:\') {
            throw '工作站主机、账户或工作盘与预期不符，未保存配置。'
        }
    }
    Save-StationConfig $ConfigPath $connection
    Write-Host '[4/4] 两次独立连接与工作盘读取均成功，配置已保存。'
    [pscustomobject]@{ RemoteHost = $identity[0]; RemoteUser = $identity[1]; WorkDrive = $identity[2]; Profile = $ConfigPath }
    return
}
$savedIdentity = $sameEndpoint -and $saved.UserName -ceq $UserName -and
    $saved.IdentityFile -ieq $IdentityFile -and $saved.HostFingerprint -ceq $HostFingerprint
$enroll = $Mode -eq 'EnrollKey'
if ($Mode -eq 'Wizard' -and -not $savedIdentity) {
    $enroll = (Read-StationValue '公钥还未授权？输入 Y 用一次 SSH 密码给自己的工作站账户登记公钥' 'N') -ieq 'Y'
}
if ($enroll) { Register-StationPersonalKey -Connection $connection }
$probe = '[Environment]::MachineName; [Security.Principal.WindowsIdentity]::GetCurrent().Name'
try {
    $identity = @(Invoke-StationSsh -Connection $connection -ScriptText $probe -VerifyPersonalKey:$enroll)
} catch {
    if ($enroll) {
        throw "公钥已登记，但用密钥重连失败，尚未保存连接配置。请检查 ssh-agent 和远端授权规则，再用公钥复测。$($_.Exception.Message)"
    }
    throw
}
if ($identity.Count -ne 2 -or @($identity | Where-Object { -not $_.Trim() }).Count) {
    throw '远端没有返回预期的 Windows 主机名和账户。请确认目标机。'
}
Save-StationConfig $ConfigPath $connection
[pscustomobject]@{ RemoteHost = $identity[0]; RemoteUser = $identity[1]; Profile = $ConfigPath }
