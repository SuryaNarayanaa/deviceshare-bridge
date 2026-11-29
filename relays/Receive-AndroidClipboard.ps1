param(
    [Parameter(Mandatory)]
    [ValidatePattern('^[A-Za-z0-9_.-]+$')]
    [string]$Serial
)

$ErrorActionPreference = 'Stop'
$adb = Get-Command adb.exe -CommandType Application | Select-Object -First 1
$scrcpy = Get-Command scrcpy.exe -CommandType Application | Select-Object -First 1
$escaped = [regex]::Escape($Serial)
$advertised = "^adb-${escaped}-\S+\s+_adb-tls-connect\._tcp\s+(\S+)"
$connected = '^(\S+:\d+|adb-' + $escaped + '-\S+)\s+device\b'

while ($true) {
    $target = $null
    foreach ($device in (& $adb.Source devices -l | Select-String -Pattern $connected)) {
        $endpoint = $device.Matches[0].Groups[1].Value
        if ((& $adb.Source -s $endpoint shell getprop ro.serialno) -ceq $Serial) {
            $target = $endpoint
            break
        }
    }
    if (-not $target) {
        $service = & $adb.Source mdns services | Select-String -Pattern $advertised | Select-Object -First 1
        if ($service) {
            $endpoint = $service.Matches[0].Groups[1].Value
            & $adb.Source connect $endpoint | Out-Null
            if ((& $adb.Source -s $endpoint shell getprop ro.serialno) -ceq $Serial) {
                $target = $endpoint
            }
        }
    }
    if ($target) {
        & $scrcpy.Source --serial $target --no-video --no-audio --no-power-on --mouse=disabled --keyboard=disabled
    }
    Start-Sleep -Seconds 5
}
