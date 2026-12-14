param(
    [Parameter(Mandatory)]
    [ValidatePattern('\A(ssh-ed25519|ssh-rsa|ecdsa-sha2-nistp(?:256|384|521)) [A-Za-z0-9+/=]+\z')]
    [string]$PublicKey
)

$ErrorActionPreference = 'Stop'

function Add-StationAuthorizedKey([string]$Path, [string]$KeyLine) {
    $directory = Split-Path -LiteralPath $Path
    foreach ($itemPath in @($directory, $Path)) {
        $item = Get-Item -LiteralPath $itemPath -Force -ErrorAction SilentlyContinue
        if ($item -and ($item.Attributes -band [IO.FileAttributes]::ReparsePoint)) {
            throw 'Refusing to enroll into a linked SSH directory or authorized_keys file.'
        }
    }
    [void][IO.Directory]::CreateDirectory($directory)
    $fileMode = [IO.FileMode]::OpenOrCreate
    for ($attempt = 0; ; $attempt++) {
        try {
            $stream = [IO.File]::Open($Path, $fileMode, [IO.FileAccess]::ReadWrite, [IO.FileShare]::Read)
            break
        } catch {
            $errorCode = $_.Exception.GetBaseException().HResult -band 0xFFFF
            if ($errorCode -ne 32 -or $attempt -ge 10) { throw }
            Start-Sleep -Milliseconds 150
        }
    }
    try {
        if ($stream.Length -gt 1MB) { throw 'The authorized_keys file is unexpectedly large.' }
        $reader = [IO.StreamReader]::new($stream, [Text.UTF8Encoding]::new($false, $true), $false, 4096, $true)
        try { $existing = $reader.ReadToEnd().TrimStart([char]0xFEFF) } finally { $reader.Dispose() }
        if ($existing.Contains([char]0)) { throw 'The authorized_keys file has an unsupported encoding.' }
        $keyType, $keyBlob = $KeyLine -split ' ', 2
        $keyPattern = '^\s*(?:(?:[^\s"\\]|"(?:[^"\\]|\\.)*")+\s+)?' +
            [regex]::Escape($keyType) + '\s+' + [regex]::Escape($keyBlob) + '(?:\s|$)'
        foreach ($line in ($existing -split '\r?\n')) {
            if (-not $line.TrimStart().StartsWith('#') -and $line -cmatch $keyPattern) { return }
        }
        $separator = if ($stream.Length -and -not $existing.EndsWith("`n")) { "`n" } else { '' }
        $data = [Text.Encoding]::ASCII.GetBytes("$separator$KeyLine`n")
        [void]$stream.Seek(0, [IO.SeekOrigin]::End)
        $stream.Write($data, 0, $data.Length)
        $stream.Flush()
    } finally { $stream.Dispose() }
}

# whoami also reports groups present in a filtered token with the deny-only flag.
$groups = & (Join-Path $env:WINDIR 'System32\whoami.exe') /groups /fo csv /nh
if ($LASTEXITCODE -ne 0 -or -not $groups) { throw 'Could not verify the Windows account group membership.' }
if ($groups -match '(?<![\d-])S-1-5-32-544(?![\d-])') {
    throw 'Automatic enrollment requires a standard Windows account. The shared administrator key store was not changed.'
}
if (-not [IO.Path]::IsPathRooted($env:USERPROFILE) -or -not [IO.Directory]::Exists($env:USERPROFILE)) {
    throw 'The Windows account has no available local profile directory.'
}
$personalKeys = Join-Path $env:USERPROFILE '.ssh\authorized_keys'
Add-StationAuthorizedKey -Path $personalKeys -KeyLine $PublicKey
Write-Output 'Personal SSH public key is present in the account authorized_keys file.'
