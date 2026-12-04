param([string]$OutputPath = (Join-Path $PSScriptRoot 'Seanergy.exe'))

$ErrorActionPreference = 'Stop'
$compiler = Join-Path $env:WINDIR 'Microsoft.NET\Framework64\v4.0.30319\csc.exe'
if (!(Test-Path -LiteralPath $compiler -PathType Leaf)) {
    throw '.NET Framework C# compiler was not found. See README.md for direct execution.'
}

$launcher = $ExecutionContext.SessionState.Path.GetUnresolvedProviderPathFromPSPath($OutputPath)
$icon = Join-Path $PSScriptRoot 'Seanergy.ico'
$sources = (Join-Path $PSScriptRoot 'LaunchAugmentLens.cs'), (Join-Path $PSScriptRoot 'SeanergyUpdater.cs')
$references = '/reference:System.Windows.Forms.dll,System.Drawing.dll,System.Net.Http.dll,System.IO.Compression.dll,System.Web.Extensions.dll'
& $compiler /nologo /target:winexe /codepage:65001 $references "/win32icon:$icon" "/out:$launcher" @sources
if ($LASTEXITCODE -ne 0) { throw 'Seanergy launcher build failed.' }
Write-Output $launcher
