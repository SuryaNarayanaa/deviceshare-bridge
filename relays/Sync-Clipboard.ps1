param(
    [ValidatePattern('^[A-Za-z0-9_][A-Za-z0-9_.@-]*$')]
    [string]$SshHost,
    [ValidatePattern('^[A-Za-z0-9_-]+$')]
    [string]$KdeDevice
)

$ErrorActionPreference = 'Stop'
if (-not ($SshHost -or $KdeDevice)) { throw 'Configure at least one clipboard destination.' }

if ($SshHost) {
    $ssh = (Get-Command ssh.exe -CommandType Application | Select-Object -First 1).Source
    $sshOptions = @('-T', '-o', 'BatchMode=yes', '-o', 'StrictHostKeyChecking=yes',
        '-o', 'ConnectTimeout=3', '-o', 'ServerAliveInterval=3', '-o', 'ServerAliveCountMax=1')
    $wayland = 'set -o pipefail; export WAYLAND_DISPLAY=$(systemctl --user show-environment | sed -n s/^WAYLAND_DISPLAY=//p); test -S /run/user/$(id -u)/$WAYLAND_DISPLAY'
    $read = "$wayland && { printf clip:; wl-paste --no-newline --type text 2>/dev/null | base64 -w0; true; }"
    $write = "$wayland && base64 -di | wl-copy --type text/plain >/dev/null 2>&1"
}
if ($KdeDevice) {
    $cli = Get-Command kdeconnect-cli.exe -CommandType Application -ErrorAction SilentlyContinue |
        Select-Object -First 1
    if ($cli) {
        $kde = $cli.Source
    } else {
        $package = Get-AppxPackage KDEe.V.KDEConnect | Select-Object -First 1
        if (-not $package) { throw 'Install KDE Connect or put kdeconnect-cli.exe on PATH.' }
        $kde = Join-Path $package.InstallLocation 'bin\kdeconnect-cli.exe'
    }
}

$lastWindows = Get-Clipboard -Raw
$lastKde = $lastWindows
$lastLinux = $null
$linuxInitialized = $false
$sentToLinux = $lastWindows
while ($true) {
    try {
        $current = Get-Clipboard -Raw
    } catch [System.Runtime.InteropServices.ExternalException] {
        Start-Sleep -Milliseconds 250
        continue
    }
    if ($KdeDevice -and $current -and $current -cne $lastKde) {
        & $kde --device $KdeDevice --send-clipboard | Out-Null
        if ($LASTEXITCODE -eq 0) { $lastKde = $current }
    }
    if ($SshHost) {
        $encoded = & $ssh @sshOptions $SshHost $read
        if ($LASTEXITCODE -eq 0 -and ($encoded | Select-Object -Last 1) -match '^clip:([A-Za-z0-9+/=]*)$') {
            $remote = [Text.Encoding]::UTF8.GetString([Convert]::FromBase64String($Matches[1]))
            try {
                $latest = Get-Clipboard -Raw
            } catch [System.Runtime.InteropServices.ExternalException] {
                Start-Sleep -Milliseconds 250
                continue
            }
            if ($linuxInitialized -and $remote -and $remote -cne $lastLinux -and
                $latest -ceq $current -and $current -ceq $lastWindows) {
                try {
                    Set-Clipboard -Value $remote
                    $current = Get-Clipboard -Raw
                } catch [System.Runtime.InteropServices.ExternalException] {
                    Start-Sleep -Milliseconds 250
                    continue
                }
                $sentToLinux = $current
            } else {
                $current = $latest
            }
            $lastLinux = $remote
            $linuxInitialized = $true
            if ($current -and $current -cne $sentToLinux) {
                $payload = [Convert]::ToBase64String([Text.Encoding]::UTF8.GetBytes($current))
                $payload | & $ssh @sshOptions $SshHost $write
                if ($LASTEXITCODE -eq 0) {
                    $sentToLinux = $current
                    $lastLinux = $current
                }
            }
        }
    }
    $lastWindows = $current
    Start-Sleep -Milliseconds 750
}
