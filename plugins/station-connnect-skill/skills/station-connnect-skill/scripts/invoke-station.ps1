[CmdletBinding(DefaultParameterSetName='Text')]
param(
    [Parameter(Mandatory,ParameterSetName='Text')][string]$ScriptText,
    [Parameter(Mandatory,ParameterSetName='File')][string]$ScriptPath,
    [string]$ConfigPath = (Join-Path $env:LOCALAPPDATA 'station-connnect-skill\connection.json'),
    [psobject]$Connection,
    [switch]$DryRun
)
$ErrorActionPreference = 'Stop'
. (Join-Path $PSScriptRoot 'station-common.ps1')
if ($null -eq $Connection) { $Connection = Get-StationConfig $ConfigPath }
if ($null -eq $Connection) { throw 'Run setup-station.ps1 to verify and save a connection first.' }
if ($PSCmdlet.ParameterSetName -eq 'File') {
    $ScriptText = [IO.File]::ReadAllText((Resolve-Path -LiteralPath $ScriptPath).Path)
}
if ([string]::IsNullOrWhiteSpace($ScriptText)) { throw 'Remote script is empty.' }
if ($DryRun) {
    Assert-StationPinnedHost $Connection
    if (-not (Test-Path -LiteralPath $Connection.IdentityFile -PathType Leaf)) {
        throw 'The specified private key file is unavailable. Re-run connection setup.'
    }
    [pscustomobject]@{
        HostName = $Connection.HostName; UserName = $Connection.UserName
        Port = $Connection.Port; HostFingerprint = $Connection.HostFingerprint; Connects = $false
    }
    return
}
Invoke-StationSsh -Connection $Connection -ScriptText $ScriptText
