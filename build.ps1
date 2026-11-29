[CmdletBinding()]
param()

$ErrorActionPreference = 'Stop'
$root = $PSScriptRoot
$dist = Join-Path $root 'dist'
$compiler = Join-Path $env:WINDIR 'Microsoft.NET\Framework64\v4.0.30319\csc.exe'
if (-not (Test-Path -LiteralPath $compiler)) {
    throw 'Build on Windows with .NET Framework 4.8 installed.'
}
New-Item -ItemType Directory -Path $dist -Force | Out-Null
$exe = Join-Path $dist 'DeviceShare.exe'
$psSync = Join-Path $root 'relays\Sync-Clipboard.ps1'
$psReceive = Join-Path $root 'relays\Receive-AndroidClipboard.ps1'
foreach ($relay in @($psSync, $psReceive)) {
    $errorsFound = $null
    [System.Management.Automation.Language.Parser]::ParseFile($relay, [ref]$null, [ref]$errorsFound) | Out-Null
    if ($errorsFound) { throw ($errorsFound | Out-String) }
}
$arguments = @(
    '/nologo', '/target:winexe', '/platform:anycpu', '/optimize+'
    "/out:$exe", '/reference:System.Windows.Forms.dll', '/reference:System.Drawing.dll'
    "/resource:$psSync,Sync-Clipboard.ps1", "/resource:$psReceive,Receive-AndroidClipboard.ps1"
    (Join-Path $root 'src\DeviceShare.cs')
)
& $compiler @arguments
if ($LASTEXITCODE -ne 0) { throw "C# compiler exited with $LASTEXITCODE." }
$version = [Diagnostics.FileVersionInfo]::GetVersionInfo($exe).FileVersion -replace '\.0$', ''
$zipName = "DeviceShare-Bridge-$version-windows.zip"
$archive = Join-Path $dist $zipName
Compress-Archive -LiteralPath @($exe, (Join-Path $root 'README.md'), (Join-Path $root 'LICENSE')) -DestinationPath $archive -Force
$sha = (Get-FileHash -LiteralPath $archive -Algorithm SHA256).Hash.ToLowerInvariant()
Set-Content -LiteralPath (Join-Path $dist "$zipName.sha256") -Value "$sha  $zipName" -Encoding Ascii
Get-Item -LiteralPath $archive
