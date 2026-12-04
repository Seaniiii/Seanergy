param(
    [Parameter(Mandatory = $true)]
    [ValidatePattern('\Av(0|[1-9][0-9]{0,8})\.(0|[1-9][0-9]{0,8})\.(0|[1-9][0-9]{0,8})\z')]
    [string]$Version,
    [string]$OutputDirectory = (Join-Path $PSScriptRoot 'dist')
)

$ErrorActionPreference = 'Stop'
$numericVersion = $Version.Substring(1)
$OutputDirectory = $ExecutionContext.SessionState.Path.GetUnresolvedProviderPathFromPSPath($OutputDirectory)
$staging = Join-Path ([IO.Path]::GetTempPath()) ('Seanergy-release-' + [guid]::NewGuid().ToString('N'))
$package = Join-Path $staging 'Seanergy'
$payload = Join-Path $package ('versions/' + $numericVersion)
$output = Join-Path $OutputDirectory 'Seanergy-Windows.zip'
$temporaryZip = Join-Path $OutputDirectory ('Seanergy-' + [guid]::NewGuid().ToString('N') + '.zip')

$runtimeFiles = @(
    'AugmentLens.ps1', 'AramKitUpdates.ps1', 'AramKitUpdater.cs',
    'AugmentIconMatcher.cs', 'AugmentVisualHints.ps1', 'augment-icon-patterns.json', 'augments.json',
    'ChampionPicker.ps1', 'ChampionSelect.ps1', 'ChampionSelectVision.cs', 'ChampionStats.ps1', 'champselect-ko.json',
    'ItemBuilds.ps1', 'LiveChampionClient.cs', 'riotgames.pem', 'SeanergyControls.cs',
    'Seanergy.ico', 'Seanergy-mark.png'
)

try {
    [void][IO.Directory]::CreateDirectory($payload)
    [void][IO.Directory]::CreateDirectory($OutputDirectory)
    & (Join-Path $PSScriptRoot 'Build.ps1') -OutputPath (Join-Path $package 'Seanergy.exe') | Out-Null

    foreach ($file in $runtimeFiles) {
        Copy-Item -LiteralPath (Join-Path $PSScriptRoot $file) -Destination $payload
    }
    foreach ($assets in @{ 'champion-art' = '*.jpg'; 'champion-icons' = '*.png' }.GetEnumerator()) {
        $destination = Join-Path $payload $assets.Key
        [void][IO.Directory]::CreateDirectory($destination)
        Get-ChildItem -LiteralPath (Join-Path $PSScriptRoot $assets.Key) -Filter $assets.Value -File |
            Copy-Item -Destination $destination
    }
    foreach ($file in @('Start.cmd', 'README.md')) {
        Copy-Item -LiteralPath (Join-Path $PSScriptRoot $file) -Destination $package
    }
    [IO.File]::WriteAllText((Join-Path $package 'current-version.txt'), $numericVersion + [Environment]::NewLine)
    Compress-Archive -LiteralPath $package -DestinationPath $temporaryZip
    if ([IO.File]::Exists($output)) {
        [IO.File]::Replace($temporaryZip, $output, $temporaryZip + '.previous')
    } else {
        [IO.File]::Move($temporaryZip, $output)
    }
    Write-Output $output
} finally {
    if ([IO.File]::Exists($temporaryZip + '.previous')) { [IO.File]::Delete($temporaryZip + '.previous') }
    if ([IO.File]::Exists($temporaryZip)) { [IO.File]::Delete($temporaryZip) }
    if ([IO.Directory]::Exists($staging)) { [IO.Directory]::Delete($staging, $true) }
}
