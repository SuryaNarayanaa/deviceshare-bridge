param(
    [ValidatePattern('^[a-zA-Z0-9][a-zA-Z0-9._-]*$')]
    [string]$SshAlias = 't3-omarchy',
    [ValidatePattern('^[a-zA-Z0-9][a-zA-Z0-9._-]*$')]
    [string]$SshHostName,
    [ValidatePattern('^[a-zA-Z0-9][a-zA-Z0-9._-]*$')]
    [string]$SshHostKeyAlias
)

$ErrorActionPreference = 'Stop'
$consolePython = & python -c 'import sys; print(sys.executable)'
if ($LASTEXITCODE -ne 0 -or -not $consolePython) {
    throw 'Install Python for Windows and add it to PATH before running this script.'
}
$python = Join-Path (Split-Path -Parent $consolePython) 'pythonw.exe'
if (-not (Test-Path -LiteralPath $python -PathType Leaf)) {
    throw 'Install Python for Windows with python.exe and pythonw.exe before running this script.'
}
if (-not (Test-Path -LiteralPath "$env:WINDIR\System32\OpenSSH\ssh.exe")) {
    throw 'Enable the Windows OpenSSH Client before running this script.'
}

$directory = Join-Path $env:LOCALAPPDATA 'DeviceShare\Desktop'
New-Item -ItemType Directory -Path $directory -Force | Out-Null
$peer = Join-Path $directory 'peer.py'
Copy-Item -LiteralPath (Join-Path $PSScriptRoot 'peer.py') -Destination $peer

$shell = New-Object -ComObject WScript.Shell
$sendTo = [Environment]::GetFolderPath('SendTo')
$startup = [Environment]::GetFolderPath('Startup')

$shortcut = $shell.CreateShortcut((Join-Path $sendTo 'Omarchy.lnk'))
$shortcut.TargetPath = $python
$shortcut.Arguments = '"' + $peer + '" queue --'
$shortcut.WorkingDirectory = $directory
$shortcut.Description = 'Queue selected files to send to Omarchy'
$shortcut.Save()

$shortcut = $shell.CreateShortcut((Join-Path $startup 'DeviceShare Desktop.lnk'))
$shortcut.TargetPath = $python
$shortcut.Arguments = '"' + $peer + '" worker ' + $SshAlias
if ($SshHostName) { $shortcut.Arguments += ' --hostname ' + $SshHostName }
if ($SshHostKeyAlias) { $shortcut.Arguments += ' --host-key-alias ' + $SshHostKeyAlias }
$shortcut.WorkingDirectory = $directory
$shortcut.Description = 'Exchange queued files with Omarchy'
$shortcut.Save()

Start-Process -FilePath $python -ArgumentList $shortcut.Arguments -WorkingDirectory $directory -WindowStyle Hidden
Write-Host 'Installed Explorer Send to > Omarchy and the DeviceShare logon worker.'
