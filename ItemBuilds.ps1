$itemBuildTips = [Windows.Forms.ToolTip]::new()
$script:buildIcons = @{ Images=@{}; RetryAt=@{}; Task=$null; Prefix=''; ForSkills=$false; Version=0 }
$itemBuildStyles = @{
    ap='주문력'; ad='공격력'; crit='치명타'; on_hit='적중 시 효과'; lethality='물리 관통력'
    hybrid='하이브리드'; tank='탱커'; support='지원'; fighter='전사'; utility='지원'
}

function Get-MissingBuildIcons($State, [string]$Prefix, [string[]]$Ids, [DateTime]$Now) {
    foreach ($id in $Ids) {
        $key = "$Prefix/$id"
        if (!$State.Images.ContainsKey($key) -and
            (!$State.RetryAt.ContainsKey($key) -or $State.RetryAt[$key] -le $Now)) { $id }
    }
}

function Update-BuildIcons([string]$Patch, [string[]]$Ids, [string]$Champion, [string[]]$SkillKeys) {
    $state = $script:buildIcons
    if ($state.Task) {
        if (!$state.Task.IsCompleted) { return }
        try {
            $downloaded = $state.Task.GetAwaiter().GetResult()
            foreach ($id in $downloaded.Keys) {
                $stream = [IO.MemoryStream]::new($downloaded[$id])
                try {
                    $original = [Drawing.Image]::FromStream($stream)
                    try {
                        $state.Images["$($state.Prefix)/$id"] = if ($state.ForSkills) {
                            @{ Skill=[Drawing.Bitmap]::new($original,24,24) }
                        } else {
                            @{ Core=[Drawing.Bitmap]::new($original,34,34); Later=[Drawing.Bitmap]::new($original,26,26) }
                        }
                        $state.Version++
                    } finally { $original.Dispose() }
                } catch {
                    Write-Verbose "$id 빌드 아이콘을 읽지 못했어요."
                } finally { $stream.Dispose() }
            }
        } catch {
            Write-Verbose '빌드 아이콘을 불러오지 못했어요.'
        } finally { $state.Task = $null }
    }

    if (!$script:kitRefresh.Client) { return }
    $now = [DateTime]::UtcNow
    $prefix = "$Patch/$Champion"
    $missing = [string[]]@(Get-MissingBuildIcons $state $prefix $SkillKeys $now)
    $forSkills = $missing.Count -gt 0
    if (!$forSkills) {
        $prefix = $Patch
        $missing = [string[]]@(Get-MissingBuildIcons $state $prefix $Ids $now)
    }
    if (!$missing.Count) { return }

    $retryAt = $now.AddMinutes(2)
    foreach ($id in $missing) { $state.RetryAt["$prefix/$id"] = $retryAt }
    $state.Prefix = $prefix
    $state.ForSkills = $forSkills
    $token = $script:kitRefresh.Cancellation.Token
    if ($forSkills) {
        $folder = if ($kitCacheFolder) { Join-Path $kitCacheFolder 'skill-icons' } else { '' }
        $state.Task = $script:kitRefresh.Client.ReadSkillIconsAsync($Patch,$Champion,$missing,$folder,$token)
    } else {
        $folder = if ($kitCacheFolder) { Join-Path $kitCacheFolder 'item-icons' } else { '' }
        $state.Task = $script:kitRefresh.Client.ReadItemIconsAsync($Patch,$missing,$folder,$token)
    }
}

function Stop-ItemBuildIcons {
    $itemBuildTips.Dispose()
    foreach ($images in $script:buildIcons.Images.Values) {
        foreach ($image in $images.Values) { $image.Dispose() }
    }
    $script:buildIcons.Images.Clear()
}

function New-ItemBuildPanel([int]$Width) {
    $panel = [Windows.Forms.Panel]::new()
    $panel.Size = [Drawing.Size]::new($Width,316)
    $panel.BackColor = Color '#1B2A36'
    $title = New-Label '아이템 빌드' 12 6 220 30 14 '#F4F7F7' -Bold
    $source = New-Label '챔피언 확인 중' 240 8 ($Width-254) 28 9 '#C3D0D7'
    $source.TextAlign = 'MiddleRight'
    $source.AutoEllipsis = $true
    $skillTitle = New-Label '스킬 선마 · 챔피언 확인 중' 12 35 ($Width-24) 23 10 '#F4F7F7' -Bold
    $panel.Controls.AddRange([Windows.Forms.Control[]]@($title,$source,$skillTitle))

    $skillWidth = [int][Math]::Floor(($Width-36)/2)
    $keyWidth = [Math]::Min(48,[int][Math]::Floor(($skillWidth-48)/4))
    $skills = @(for ($i=0; $i -lt 2; $i++) {
        $column = 12 + ($skillWidth+12)*$i
        $sample = New-Label '' $column 60 $skillWidth 20 9 '#88E3C4'
        $sample.AutoEllipsis = $true
        $panel.Controls.Add($sample)
        $arrows = @()
        $slots = @(for ($j=0; $j -lt 4; $j++) {
            $left = $column + ($keyWidth+15)*$j
            $image = [Windows.Forms.PictureBox]::new()
            $image.SetBounds($left,83,24,24)
            $image.SizeMode = 'CenterImage'
            $image.Visible = $false
            $key = New-Label '' ($left+25) 80 ($keyWidth-25) 30 10 '#F4F7F7' -Bold
            $key.TextAlign = 'MiddleCenter'
            $panel.Controls.AddRange([Windows.Forms.Control[]]@($image,$key))
            if ($j -lt 3) {
                $arrow = New-Label '→' ($left+$keyWidth) 80 15 30 10 '#9BB6C3'
                $arrow.Visible = $false
                $panel.Controls.Add($arrow)
                $arrows += $arrow
            }
            @{ Image=$image; Key=$key }
        })
        @{ Sample=$sample; Slots=$slots; Arrows=$arrows }
    })
    $laterLeft = [Math]::Min(424,[int]($Width*.57))
    $coreWidth = [Math]::Min(118,[int][Math]::Floor(($laterLeft-54)/3))
    $laterWidth = [Math]::Min(104,[int][Math]::Floor(($Width-$laterLeft-12)/3))
    $rows = @(for ($i=0; $i -lt 3; $i++) {
        $top = 122 + 62 * $i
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
    return @{ Panel=$panel; Source=$source; SkillTitle=$skillTitle; Skills=$skills; Rows=$rows
        ChampionId=''; RiotId=''; Snapshot=$null; Ids=@(); SkillKeys=@(); IconVersion=0 }
}

function Set-BuildSkillOrders($View, $Snapshot, [string]$Patch) {
    $options = @(if ($Snapshot) { $Snapshot.SkillOrderOptions })
    $View.SkillTitle.Text = if (!$View.ChampionId) { '스킬 선마 · 챔피언 확인 중' }
        elseif (!$options.Count -and (!$Snapshot -or !$Snapshot.HasSkillOrderData)) { '스킬 선마 · 데이터 대기 중' }
        elseif (!$options.Count) { '스킬 선마 · 집계 없음' }
        else { '스킬 선마 · 선택 수 기준' }
    for ($i=0; $i -lt $View.Skills.Count; $i++) {
        $row = $View.Skills[$i]
        $order = if ($i -lt $options.Count) { $options[$i] }
        $keys = @(if ($order) { $order.order -split '>' })
        $row.Sample.Text = if ($order) { '{0}순위 · {1:N0}경기' -f ($i+1),$order.sampleCount } else { '' }
        for ($j=0; $j -lt $row.Slots.Count; $j++) {
            $slot = $row.Slots[$j]
            $key = if ($j -lt $keys.Count) { $keys[$j] } else { '' }
            $icon = if ($key) { $script:buildIcons.Images["$Patch/$($View.RiotId)/$key"] }
            $slot.Image.Image = if ($icon) { $icon.Skill }
            $slot.Image.Visible = [bool]$icon
            $slot.Key.Left = $slot.Image.Left + $(if ($icon) { 25 } else { 12 })
            $slot.Key.Text = $key
        }
        for ($j=0; $j -lt $row.Arrows.Count; $j++) { $row.Arrows[$j].Visible = $j + 1 -lt $keys.Count }
    }
}

function Set-ItemBuildSlots($Slots, [string[]]$Names, [string[]]$Ids, [string]$Patch, [string]$Size) {
    for ($i=0; $i -lt $Slots.Count; $i++) {
        $slot = $Slots[$i]
        $name = if ($i -lt $Names.Count) { $Names[$i] } else { '' }
        $icon = if ($i -lt $Ids.Count) { $script:buildIcons.Images["$Patch/$($Ids[$i])"] }
        $slot.Image = if ($icon) { $icon[$Size] }
        $slot.Text = if ($icon) { '' } else { $name }
        $slot.AccessibleName = $name
        $itemBuildTips.SetToolTip($slot,$name)
    }
}

function Set-ItemBuildPanel($View, [string]$ChampionId) {
    $snapshot = if ($ChampionId) { Get-KitSnapshot $ChampionId }
    $champion = if ($ChampionId) { (Get-ChampionSelectCatalog).Champions[$ChampionId] }
    $patch = if ($snapshot) { $snapshot.patch } else { '' }
    $changed = $View.ChampionId -cne $ChampionId -or ![object]::ReferenceEquals($View.Snapshot,$snapshot)
    if ($changed) {
        $View.ChampionId = $ChampionId
        $View.Snapshot = $snapshot
        $View.RiotId = if ($champion) { $champion.RiotId } else { '' }
        $View.SkillKeys = @(if ($snapshot -and $View.RiotId -and $View.RiotId -ne 'Aphelios') {
            $snapshot.SkillOrderOptions | ForEach-Object { $_.order -split '>' } | Select-Object -Unique
        })
        $View.Ids = @(if ($snapshot -and $snapshot.HasItemBuildIds) {
            $snapshot.itemBuilds | ForEach-Object { $_.itemIds; $_.laterItemIds } | Select-Object -Unique
        })
    }
    if ($View.Ids.Count -or $View.SkillKeys.Count) { Update-BuildIcons $patch $View.Ids $View.RiotId $View.SkillKeys }
    if (!$changed -and $View.IconVersion -eq $script:buildIcons.Version) { return }
    $View.IconVersion = $script:buildIcons.Version

    $builds = @(if ($snapshot -and $snapshot.HasItemBuilds) { $snapshot.itemBuilds })
    $View.Source.Text = if (!$champion) { '챔피언 확인 중' }
        elseif (!$snapshot -or !$snapshot.HasItemBuilds) { "$($champion.Name) · 빌드 데이터 대기 중" }
        elseif (!$builds.Count) { "$($champion.Name) · 빌드 집계 없음" }
        else { "$($champion.Name) · ARAMKit v$patch" }
    $View.Panel.SuspendLayout()
    try {
        Set-BuildSkillOrders $View $snapshot $patch
        for ($i=0; $i -lt $View.Rows.Count; $i++) {
            $row = $View.Rows[$i]
            $build = if ($i -lt $builds.Count) { $builds[$i] }
            $kind = $itemBuildStyles[[string](Get-KitValue $build 'archetype')]
            $row.Summary.Text = if ($build) {
                $rate = Get-KitValue $build 'winRate'
                $rateText = if (($rate -is [double] -or $rate -is [decimal] -or $rate -is [int] -or $rate -is [long]) -and
                    $rate -ge 0 -and $rate -le 1) { '승률 {0:N1}%' -f (100 * $rate) } else { '승률 —' }
                $prefix = if ($kind) { "$kind · " } else { '' }
                '{0}{1} · {2:N0}경기' -f $prefix,$rateText,$build.sampleCount
            } else { '' }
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
