[CmdletBinding()]
param(
    [string]$Go = 'go.exe',
    [string]$Sdk = $env:ANDROID_SDK_ROOT,
    [string]$KeyStore,
    [string]$KeyAlias = 'deviceshare'
)

$ErrorActionPreference = 'Stop'
$root = Join-Path $PSScriptRoot 'standalone'
$dist = Join-Path $PSScriptRoot 'dist'
New-Item -ItemType Directory -Path $dist -Force | Out-Null
$previousGoOS = $env:GOOS
$previousGoArch = $env:GOARCH
$previousCgo = $env:CGO_ENABLED
$work = $null
$artifacts = @()
if ($KeyStore) {
    if (-not $Sdk -or -not $env:DEVICESHARE_ANDROID_KEY_PASSWORD) {
        throw 'Set the Android SDK path and DEVICESHARE_ANDROID_KEY_PASSWORD to build a signed APK.'
    }
    $KeyStore = (Resolve-Path -LiteralPath $KeyStore).Path
    $Sdk = (Resolve-Path -LiteralPath $Sdk).Path
}
function Invoke-BuildTool {
    param([string]$Tool, [string[]]$Arguments)
    & $Tool @Arguments
    if ($LASTEXITCODE -ne 0) { throw "$Tool exited with $LASTEXITCODE." }
}
Push-Location $root
try {
    $env:CGO_ENABLED = '0'
    $env:GOOS = 'windows'
    $env:GOARCH = 'amd64'
    $exe = Join-Path $dist 'DeviceShare-windows-x64.exe'
    Invoke-BuildTool $Go @('build','-buildvcs=false','-trimpath','-ldflags','-H=windowsgui','-o',$exe,'.')
    $artifacts += $exe
    if ($KeyStore) {
        $androidJar = Join-Path $Sdk 'platforms\android-36\android.jar'
        $tools = Join-Path $Sdk 'build-tools\36.0.0'
        $work = Join-Path ([IO.Path]::GetTempPath()) ("deviceshare-build-" + [guid]::NewGuid())
        $classes = Join-Path $work 'classes'
        New-Item -ItemType Directory -Path $classes -Force | Out-Null
        $zxing = Join-Path $work 'zxing-core-3.5.4.jar'
        Invoke-BuildTool 'curl.exe' @('-fsSL','--max-time','60',
            'https://repo.maven.apache.org/maven2/com/google/zxing/core/3.5.4/core-3.5.4.jar','-o',$zxing)
        if ((Get-FileHash -LiteralPath $zxing).Hash -ne '71DE5D89341B5FCF5DD89DA7F44E84D825D0E084CDF3EC77C9ABE26B0F0CEB13') {
            throw 'ZXing dependency checksum did not match.'
        }
        Invoke-BuildTool 'javac.exe' @('--release','8','-classpath',"$androidJar;$zxing",'-d',$classes,
            (Join-Path $root 'android\MainActivity.java'))
        $jar = Join-Path $work 'classes.jar'
        Invoke-BuildTool 'jar.exe' @('cf',$jar,'-C',$classes,'.')
        Invoke-BuildTool (Join-Path $tools 'd8.bat') @('--lib',$androidJar,'--min-api','26','--output',$work,$jar,$zxing)
        $unsigned = Join-Path $work 'unsigned.apk'
        $aligned = Join-Path $work 'aligned.apk'
        Invoke-BuildTool (Join-Path $tools 'aapt2.exe') @('link','-I',$androidJar,'--manifest',
            (Join-Path $root 'android\AndroidManifest.xml'),'-A',(Join-Path $root 'web'),'-o',$unsigned)
        Invoke-BuildTool 'jar.exe' @('uf',$unsigned,'-C',$work,'classes.dex')
        Invoke-BuildTool (Join-Path $tools 'zipalign.exe') @('-f','4',$unsigned,$aligned)
        $apk = Join-Path $dist 'DeviceShare-android.apk'
        Invoke-BuildTool (Join-Path $tools 'apksigner.bat') @('sign','--v4-signing-enabled','false','--ks',$KeyStore,'--ks-key-alias',$KeyAlias,
            '--ks-pass','env:DEVICESHARE_ANDROID_KEY_PASSWORD','--out',$apk,$aligned)
        Invoke-BuildTool (Join-Path $tools 'apksigner.bat') @('verify','--verbose',$apk)
        $artifacts += $apk
    }
    Get-Item -LiteralPath $artifacts
} finally {
    Pop-Location
    $env:GOOS = $previousGoOS
    $env:GOARCH = $previousGoArch
    $env:CGO_ENABLED = $previousCgo
    if ($work -and (Test-Path -LiteralPath $work)) {
        $resolvedWork = (Resolve-Path -LiteralPath $work).Path
        if ($resolvedWork -eq $work) {
            Remove-Item -LiteralPath $resolvedWork -Recurse -Force
        }
    }
}
