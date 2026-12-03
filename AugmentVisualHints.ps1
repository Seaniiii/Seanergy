$script:augmentIconMatcher = $null

function Initialize-AugmentVisualHints {
    $path = Join-Path $PSScriptRoot 'augment-icon-patterns.json'
    if (![IO.File]::Exists($path)) { return }
    try {
        Add-Type -Path (Join-Path $PSScriptRoot 'AugmentIconMatcher.cs') -ReferencedAssemblies System.dll,System.Core.dll,System.Drawing.dll
        $library = ConvertFrom-Json -InputObject ([IO.File]::ReadAllText($path))
        if ($library.grid -ne 20) { return }
        $matcher = [AugmentIconMatcher]::new()
        foreach ($entry in $library.patterns.PSObject.Properties) { $matcher.Add($entry.Name,$entry.Value) }
        $script:augmentIconMatcher = $matcher
    } catch {
        Write-Verbose '증강 아이콘 보조 인식을 초기화하지 못했어요.'
    }
}

function Get-AugmentVisualCandidates([Drawing.Bitmap]$Frame, [Drawing.Size]$Canvas, [Drawing.Point]$Offset,
    [OfferLayout]$Layout, [int]$Index) {
    if (!$script:augmentIconMatcher -or !$script:kitAugmentNames.Count) { return }
    $center = [int][Math]::Round($Layout.Center($Canvas,$Index) + $Canvas.Height * .005) - $Offset.X
    $top = [int][Math]::Round($Canvas.Height * .138) - $Offset.Y
    $rarity = [AugmentIconMatcher]::ReadRarity($Frame,$center,$top,$Canvas.Height)

    $choices = @($script:kitAugmentNames.GetEnumerator() | Where-Object {
        $_.Value -and (!$rarity -or $_.Value.rarity -eq $rarity)
    })
    $icons = [string[]]@($choices | ForEach-Object { $_.Value.icon } | Where-Object { $_ } | Select-Object -Unique)
    $iconY = [int][Math]::Round($Canvas.Height * .287) - $Offset.Y
    $hits = $script:augmentIconMatcher.Match($Frame,$center,$iconY,$Canvas.Height,$icons)
    if ($hits.Count) {
        $choices | Where-Object { $_.Value.icon -in $hits } | ForEach-Object Key
    } elseif ($rarity) {
        $choices | ForEach-Object Key
    }
}
