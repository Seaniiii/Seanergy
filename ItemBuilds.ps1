$itemBuildTips = [Windows.Forms.ToolTip]::new()
$script:itemBuildIcons = @{ Images=@{}; RetryAt=@{}; Task=$null; Patch=''; Version=0 }
$itemBuildStyles = @{
    ap='주문력'; ad='공격력'; crit='치명타'; on_hit='적중 시 효과'; lethality='물리 관통력'
    hybrid='하이브리드'; tank='탱커'; support='지원'; fighter='전사'; utility='지원'
}

function Update-ItemBuildIcons([string]$Patch, [string[]]$Ids) {
    $state = $script:itemBuildIcons
    if ($state.Task) {
        if (!$state.Task.IsCompleted) { return }
        try {
            $downloaded = $state.Task.GetAwaiter().GetResult()
            foreach ($id in $downloaded.Keys) {
                $stream = [IO.MemoryStream]::new($downloaded[$id])
                try {
                    $original = [Drawing.Image]::FromStream($stream)
                    try {
                        $state.Images["$($state.Patch)/$id"] = @{
                            Core=[Drawing.Bitmap]::new($original,34,34)
                            Later=[Drawing.Bitmap]::new($original,26,26)
                        }
                        $state.Version++
                    } finally { $original.Dispose() }
                } catch {
                    Write-Verbose "아이템 $id 아이콘을 읽지 못했어요."
                } finally { $stream.Dispose() }
            }
        } catch {
            Write-Verbose '아이템 아이콘을 불러오지 못했어요.'
        } finally { $state.Task = $null }
    }

    if (!$Ids.Count -or !$script:kitRefresh.Client) { return }
    $now = [DateTime]::UtcNow
    $missing = [string[]]@($Ids | Where-Object {
        $key = "$Patch/$_"
        !$state.Images.ContainsKey($key) -and
            (!$state.RetryAt.ContainsKey($key) -or $state.RetryAt[$key] -le $now)
    })
    if (!$missing.Count) { return }

    $retryAt = $now.AddMinutes(2)
    foreach ($id in $missing) { $state.RetryAt["$Patch/$id"] = $retryAt }
    $state.Patch = $Patch
    $folder = if ($kitCacheFolder) { Join-Path $kitCacheFolder 'item-icons' } else { '' }
    $state.Task = $script:kitRefresh.Client.ReadItemIconsAsync($Patch,$missing,$folder,$script:kitRefresh.Cancellation.Token)
}

function Stop-ItemBuildIcons {
    $itemBuildTips.Dispose()
    foreach ($images in $script:itemBuildIcons.Images.Values) {
        $images.Core.Dispose()
        $images.Later.Dispose()
    }
    $script:itemBuildIcons.Images.Clear()
}

function New-ItemBuildPanel([int]$Width) {
    $panel = [Windows.Forms.Panel]::new()
    $panel.Size = [Drawing.Size]::new($Width,236)
    $panel.BackColor = Color '#1B2A36'
    $title = New-Label '아이템 빌드' 12 6 220 30 14 '#F4F7F7' -Bold
    $source = New-Label '챔피언 확인 중' 240 8 ($Width-254) 28 9 '#C3D0D7'
    $source.TextAlign = 'MiddleRight'
    $source.AutoEllipsis = $true
    $panel.Controls.AddRange([Windows.Forms.Control[]]@($title,$source))

    $laterLeft = [Math]::Min(424,[int]($Width*.57))
    $coreWidth = [Math]::Min(118,[int][Math]::Floor(($laterLeft-54)/3))
    $laterWidth = [Math]::Min(104,[int][Math]::Floor(($Width-$laterLeft-12)/3))
    $rows = @(for ($i=0; $i -lt 3; $i++) {
        $top = 42 + 62 * $i
        $summary = New-Label '' 12 $top ($laterLeft-22) 18 9 '#88E3C4'
        $summary.AutoEllipsis = $true
        $laterStatus = New-Label '' $laterLeft $top ($Width-$laterLeft-12) 18 9 '#C3D0D7'
        $panel.Controls.AddRange([Windows.Forms.Control[]]@($summary,$laterStatus))
        $arrows = @()
        $later = @()
        $core = @(for ($slot=0; $slot -lt 3; $slot++) {
            $left = 12 + ($coreWidth+20)*$slot
            $main = New-Label '' $left ($top+20) $coreWidth 35 9 '#F4F7F7'
            $main.TextAlign = 'MiddleCenter'
            $main.AutoEllipsis = $true
            $panel.Controls.Add($main)
            if ($slot -lt 2) {
                $arrow = New-Label '→' ($left+$coreWidth) ($top+20) 20 35 13 '#9BB6C3'
                $arrow.TextAlign = 'MiddleCenter'
                $arrow.Visible = $false
                $panel.Controls.Add($arrow)
                $arrows += $arrow
            }
            $extra = New-Label '' ($laterLeft+$slot*$laterWidth) ($top+24) $laterWidth 29 9 '#C3D0D7'
            $extra.TextAlign = 'MiddleCenter'
            $extra.AutoEllipsis = $true
            $panel.Controls.Add($extra)
            $later += $extra
            $main
        })
        @{ Core=$core; Later=$later; Arrows=$arrows; Summary=$summary; LaterStatus=$laterStatus }
    })
    return @{ Panel=$panel; Source=$source; Rows=$rows; ChampionId=''; Snapshot=$null; Ids=@(); IconVersion=0 }
}

function Set-ItemBuildSlots($Slots, [string[]]$Names, [string[]]$Ids, [string]$Patch, [string]$Size) {
    for ($i=0; $i -lt $Slots.Count; $i++) {
        $slot = $Slots[$i]
        $name = if ($i -lt $Names.Count) { $Names[$i] } else { '' }
        $icon = if ($i -lt $Ids.Count) { $script:itemBuildIcons.Images["$Patch/$($Ids[$i])"] }
        $slot.Image = if ($icon) { $icon[$Size] }
        $slot.Text = if ($icon) { '' } else { $name }
        $slot.AccessibleName = $name
        $itemBuildTips.SetToolTip($slot,$name)
    }
}

function Set-ItemBuildPanel($View, [string]$ChampionId) {
    $snapshot = if ($ChampionId) { Get-KitSnapshot $ChampionId }
    $changed = $View.ChampionId -cne $ChampionId -or ![object]::ReferenceEquals($View.Snapshot,$snapshot)
    if ($changed) {
        $View.ChampionId = $ChampionId
        $View.Snapshot = $snapshot
        $View.Ids = @(if ($snapshot -and $snapshot.HasItemBuildIds) {
            $snapshot.itemBuilds | ForEach-Object { $_.itemIds; $_.laterItemIds } | Select-Object -Unique
        })
    }
    if ($View.Ids.Count) { Update-ItemBuildIcons $snapshot.patch $View.Ids }
    if (!$changed -and $View.IconVersion -eq $script:itemBuildIcons.Version) { return }
    $View.IconVersion = $script:itemBuildIcons.Version

    $champion = if ($ChampionId) { (Get-ChampionSelectCatalog).Champions[$ChampionId] }
    $builds = @(if ($snapshot -and $snapshot.HasItemBuilds) { $snapshot.itemBuilds })
    $patch = if ($snapshot) { $snapshot.patch } else { '' }
    $View.Source.Text = if (!$champion) { '챔피언 확인 중' }
        elseif (!$snapshot -or !$snapshot.HasItemBuilds) { "$($champion.Name) · 빌드 데이터 대기 중" }
        elseif (!$builds.Count) { "$($champion.Name) · 빌드 집계 없음" }
        else { "$($champion.Name) · ARAMKit v$patch" }

    $View.Panel.SuspendLayout()
    try {
        for ($i=0; $i -lt $View.Rows.Count; $i++) {
            $row = $View.Rows[$i]
            $build = if ($i -lt $builds.Count) { $builds[$i] }
            $kind = $itemBuildStyles[[string](Get-KitValue $build 'archetype')]
            $row.Summary.Text = if ($build -and $kind) { '{0} · 표본 {1:N0}경기' -f $kind,$build.sampleCount }
                elseif ($build) { '표본 {0:N0}경기' -f $build.sampleCount } else { '' }
            $row.LaterStatus.Text = if (!$build) { '' }
                elseif (!$snapshot.HasItemBuildDetails) { '후속 아이템 확인 중' }
                elseif (!$build.laterItems.Count) { '후속 아이템 집계 없음' }
                elseif ($i -eq 0) { '후속 후보' } else { '' }

            $coreNames = @(Get-KitValue $build 'items')
            $laterNames = @(if ($snapshot -and $snapshot.HasItemBuildDetails) { Get-KitValue $build 'laterItems' })
            $coreIds = @(if ($snapshot -and $snapshot.HasItemBuildIds) { Get-KitValue $build 'itemIds' })
            $laterIds = @(if ($snapshot -and $snapshot.HasItemBuildIds) { Get-KitValue $build 'laterItemIds' })
            Set-ItemBuildSlots $row.Core $coreNames $coreIds $patch 'Core'
            Set-ItemBuildSlots $row.Later $laterNames $laterIds $patch 'Later'
            foreach ($arrow in $row.Arrows) { $arrow.Visible = [bool]$build }
        }
    } finally { $View.Panel.ResumeLayout() }
}
