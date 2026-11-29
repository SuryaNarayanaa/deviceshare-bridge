[CmdletBinding()]
param(
    [string]$Go = 'go.exe',
    [string]$Sdk = $env:ANDROID_SDK_ROOT,
    [string]$KeyStore,
    [string]$KeyAlias = 'deviceshare'
)

$ErrorActionPreference = 'Stop'
$root = $PSScriptRoot
$dist = Join-Path (Split-Path -Parent $root) 'dist\standalone'
New-Item -ItemType Directory -Path $dist -Force | Out-Null
$env:CGO_ENABLED = '0'
function Invoke-BuildTool {
    param([string]$Tool, [string[]]$Arguments)
    & $Tool @Arguments
    if ($LASTEXITCODE -ne 0) { throw "$Tool exited with $LASTEXITCODE." }
}
Push-Location $root
try {
    $env:GOOS = 'windows'
    $env:GOARCH = 'amd64'
    Invoke-BuildTool $Go @('build','-trimpath','-ldflags','-H=windowsgui','-o',
        (Join-Path $dist 'DeviceShare-windows-x64.exe'), '.')
    $env:GOOS = 'linux'
    foreach ($arch in @('amd64','arm64')) {
        $env:GOARCH = $arch
        $binary = Join-Path $dist "DeviceShare-linux-$arch"
        Invoke-BuildTool $Go @('build','-trimpath','-o',$binary,'.')
        $archive = "$binary.tar.gz"
        Invoke-BuildTool 'python.exe' @('-c',
            "import sys,tarfile; t=tarfile.open(sys.argv[2],'w:gz'); x=t.gettarinfo(sys.argv[1],'deviceshare'); x.mode=0o755; x.uid=x.gid=0; x.uname=x.gname=''; f=open(sys.argv[1],'rb'); t.addfile(x,f); f.close(); t.close()",
            $binary,$archive)
    }
    if ($KeyStore) {
        if (-not $Sdk -or -not $env:DEVICESHARE_ANDROID_KEY_PASSWORD) {
            throw 'Set Android SDK and DEVICESHARE_ANDROID_KEY_PASSWORD to build a signed APK.'
        }
        $androidJar = Join-Path $Sdk 'platforms\android-36\android.jar'
        $tools = Join-Path $Sdk 'build-tools\36.0.0'
        $work = Join-Path $dist 'android-build'
        $classes = Join-Path $work 'classes'
        New-Item -ItemType Directory -Path $classes -Force | Out-Null
        $zxing = Join-Path $work 'zxing-core-3.5.4.jar'
        if (-not (Test-Path -LiteralPath $zxing)) {
            Invoke-BuildTool 'curl.exe' @('-fsSL','--max-time','60',
                'https://repo.maven.apache.org/maven2/com/google/zxing/core/3.5.4/core-3.5.4.jar','-o',$zxing)
        }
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
        Invoke-BuildTool (Join-Path $tools 'apksigner.bat') @('sign','--ks',$KeyStore,'--ks-key-alias',$KeyAlias,
            '--ks-pass','env:DEVICESHARE_ANDROID_KEY_PASSWORD','--out',$apk,$aligned)
        Invoke-BuildTool (Join-Path $tools 'apksigner.bat') @('verify','--verbose',$apk)
    }
    Get-ChildItem -LiteralPath $dist -File | Where-Object { $_.Name -match '\.(exe|gz|apk)$' } |
        Sort-Object Name | ForEach-Object { "$((Get-FileHash -LiteralPath $_.FullName).Hash.ToLowerInvariant())  $($_.Name)" } |
        Set-Content -LiteralPath (Join-Path $dist 'SHA256SUMS') -Encoding Ascii
    Get-ChildItem -LiteralPath $dist -File | Where-Object { $_.Name -match '\.(exe|gz|apk)$|^SHA256SUMS$' }
} finally { Pop-Location }
