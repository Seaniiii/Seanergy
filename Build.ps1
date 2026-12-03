$ErrorActionPreference = 'Stop'
$compiler = Join-Path $env:WINDIR 'Microsoft.NET\Framework64\v4.0.30319\csc.exe'
if (!(Test-Path -LiteralPath $compiler -PathType Leaf)) {
    throw '.NET Framework C# compiler was not found. See README.md for direct execution.'
}

$launcher = Join-Path $PSScriptRoot 'Seanergy.exe'
$icon = Join-Path $PSScriptRoot 'Seanergy.ico'
$source = Join-Path $PSScriptRoot 'LaunchAugmentLens.cs'
& $compiler /nologo /target:winexe /codepage:65001 /reference:System.Windows.Forms.dll "/win32icon:$icon" "/out:$launcher" $source
if ($LASTEXITCODE -ne 0) { throw 'Seanergy launcher build failed.' }
Write-Output $launcher
