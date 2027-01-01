$script:championPicker = @{
    Snapshot=$null; Signature=''; GameId=0; ProcessId=0; LastRead=[DateTime]::MinValue
    Task=$null; Trading=$null; ChangingSpell=$false; NoticeUntil=[DateTime]::MinValue
    SpellKey=''; SpellTask=$null; SpellOptions=@{}; SpellImages=@{}; NextSpellRead=[DateTime]::MinValue
    BaseHeight=$form.ClientSize.Height; Portraits=@{}
}

$pickerPanel = [Windows.Forms.Panel]::new()
$pickerPanel.SetBounds(0,60,$uiWidth,0)
$pickerWidth = $uiWidth-76
$halfWidth = [int](($pickerWidth-28)/2)
$pickerPanel.BackColor = $form.BackColor
$pickerContent = [Windows.Forms.Panel]::new()
$pickerContent.Width = $uiWidth
$pickerContent.AutoScroll = $true
$pickerPanel.Visible = $false
$homePanel.Controls.Add($pickerPanel)

$pickerPanel.Controls.Add((New-Label '무작위 총력전  /  아수라장' 32 8 400 23 10 '#C3D0D7'))
$pickerTitle = New-Label '챔피언 선택' 30 32 380 48 24 '#F4F7F7' -Bold
$pickerNotice = New-Label '' 240 36 ($uiWidth-464) 32 10 '#C3D0D7'
$pickerNotice.TextAlign = 'MiddleRight'
$pickerPanel.Controls.Add((New-Label '남은 시간' ($uiWidth-122) 7 82 24 10 '#C3D0D7'))
$pickerCountdown = New-Label '' ($uiWidth-224) 32 180 42 19 '#88E3C4' -Bold
$pickerCountdown.TextAlign = 'MiddleRight'
$benchTitle = New-Label '대기석' 32 0 160 32 15 '#F4F7F7' -Bold
$benchState = New-Label '' ($uiWidth-259) 0 215 31 10 '#C3D0D7'
$benchState.TextAlign = 'MiddleRight'
$pickerPanel.Controls.Add($benchState)
$teamTitle = New-Label '우리 팀' 32 0 200 32 15 '#F4F7F7' -Bold
$spellPanel = [Windows.Forms.Panel]::new()
$spellPanel.SetBounds((32+$halfWidth+28),51,$halfWidth,74)
$spellPanel.Visible = $false
$spellTitle = New-Label '소환사 주문' 0 1 175 32 15 '#F4F7F7' -Bold
$spellStatus = New-Label '주문 목록 확인 중' 0 36 $halfWidth 38 9 '#BBD0DC'
$spellPanel.Controls.AddRange([Windows.Forms.Control[]]@($spellTitle,$spellStatus))
$spellsPerLine = [Math]::Max(4,[Math]::Min(8,[int][Math]::Floor(($halfWidth-28)/58)))
$spellRows = @(for ($slot = 1; $slot -le 2; $slot++) {
     $top = 39 + 55 * ($slot - 1)
    $key = if ($slot -eq 1) { 'D' } else { 'F' }
    $caption = New-Label $key 0 $top 24 50 11 '#BBD0DC' -Bold
    $caption.TextAlign = [Drawing.ContentAlignment]::MiddleCenter
    $choices = [Windows.Forms.FlowLayoutPanel]::new()
    $choices.SetBounds(28,$top,($halfWidth-28),52)
    $choices.WrapContents = $true
    $choices.AccessibleName = "$key 소환사 주문"
    $caption.Visible = $choices.Visible = $false
    $spellPanel.Controls.AddRange([Windows.Forms.Control[]]@($caption,$choices))
    @{ Slot=$slot; Key=$key; Caption=$caption; Choices=$choices }
})
$candidateCards = [Windows.Forms.FlowLayoutPanel]::new()
$benchCards = [Windows.Forms.FlowLayoutPanel]::new()
$teamCards = [Windows.Forms.FlowLayoutPanel]::new()
foreach ($row in @($candidateCards,$benchCards,$teamCards)) {
    $row.Left = 32
    $row.Width = $pickerWidth
    $row.WrapContents = $false
    $row.AutoScroll = $true
}
$benchCards.AccessibleName = '대기석 챔피언'
$pickerItemBuilds = New-ItemBuildPanel $pickerWidth
$pickerItemBuilds.Panel.Left = 32
$pickerPanel.Controls.AddRange([Windows.Forms.Control[]]@(
    $pickerTitle,$pickerNotice,$pickerCountdown,$benchTitle,$benchCards,$pickerContent
))
$pickerContent.Controls.AddRange([Windows.Forms.Control[]]@(
    $spellPanel,$candidateCards,$teamTitle,$teamCards,$pickerItemBuilds.Panel
))
$pickerTips = [Windows.Forms.ToolTip]::new()

function Get-ChampionPickerPortrait($Champion, [int]$Size) {
    if (!$Champion -or $Champion.RiotId -notmatch '^[A-Za-z0-9]+$') { return }
    $key = "$($Champion.RiotId)-$Size"
    $images = $script:championPicker.Portraits
    if (!$images.ContainsKey($key)) {
        $path = Join-Path $PSScriptRoot "champion-icons/$($Champion.RiotId).png"
        if (![IO.File]::Exists($path)) { return }
        $original = [Drawing.Image]::FromFile($path)
        try { $images[$key] = [Drawing.Bitmap]::new($original,$Size,$Size) }
        finally { $original.Dispose() }
    }
    return $images[$key]
}

function Test-ChampionPickerActionReady {
    $state = $script:championPicker
    $snapshot = $state.Snapshot
    return !$state.Task -and $riotProfile.Cancellation -and $snapshot -and $snapshot.GameId -gt 0 -and
        ([DateTime]::UtcNow - $state.LastRead).TotalSeconds -lt 2.5
}

function Test-ChampionTradeRecentlySubmitted($Choice) {
    $state = $script:championPicker
    $previous = $state.Trading
    return $previous -and [DateTime]::UtcNow -lt $state.NoticeUntil -and
        $previous.Snapshot.GameId -eq $Choice.Snapshot.GameId -and $previous.Slot.TradeId -eq $Choice.Slot.TradeId
}

function Set-ChampionPickerEnabled {
    $snapshot = $script:championPicker.Snapshot
    $open = Test-ChampionPickerActionReady
    foreach ($button in @($candidateCards.Controls) + @($benchCards.Controls)) {
        $button.Enabled = $open -and (!$button.Tag.FromBench -or
            ($snapshot.CurrentChampionId -gt 0 -and $snapshot.Candidates.Count -eq 0))
    }
    foreach ($button in $teamCards.Controls | Where-Object { $_ -is [Windows.Forms.Button] }) {
        $button.Enabled = $open -and !(Test-ChampionTradeRecentlySubmitted $button.Tag)
    }
    foreach ($row in $spellRows) {
        $row.Choices.Enabled = $open -and $snapshot.CanChooseSpells
    }
}

function Submit-ChampionPicker($Choice) {
    $state = $script:championPicker
    $snapshot = $state.Snapshot
    if (!(Test-ChampionPickerActionReady) -or $snapshot.GameId -ne $Choice.GameId -or
        $snapshot.ProcessId -ne $Choice.ProcessId) { return }

    $state.Trading = $null
    $pickerNotice.Text = '롤에 선택 전달 중'
    $state.Task = $liveChampion.Client.ChooseChampionAsync(
        $snapshot.ProcessId,$snapshot.GameId,$Choice.Id,$Choice.FromBench,$riotProfile.Cancellation.Token)
    Set-ChampionPickerEnabled
}

function Submit-ChampionTrade($Choice) {
    if (!(Test-ChampionPickerActionReady) -or (Test-ChampionTradeRecentlySubmitted $Choice)) { return }
    $state = $script:championPicker
    $current = $state.Snapshot
    if ($Choice.Snapshot.GameId -ne $current.GameId -or $Choice.Snapshot.ProcessId -ne $current.ProcessId) { return }
    $state.Trading = $Choice
    $pickerNotice.Text = '교환 신청 보내는 중'
    $state.Task = $liveChampion.Client.RequestChampionTradeAsync(
        $Choice.Snapshot,$Choice.Slot,$riotProfile.Cancellation.Token)
    Set-ChampionPickerEnabled
}

function Submit-ChampionPickerSpell($Choice) {
    if (!(Test-ChampionPickerActionReady)) { return }
    $state = $script:championPicker
    $snapshot = $state.Snapshot
    if (!$snapshot.CanChooseSpells) { return }
    $selected = if ($Choice.Slot -eq 1) { $snapshot.Spell1Id } else { $snapshot.Spell2Id }
    if ($Choice.Id -eq $selected) { return }

    $state.ChangingSpell = $true
    $state.Trading = $null
    $pickerNotice.Text = '주문 변경 중'
    $state.Task = $liveChampion.Client.ChooseSummonerSpellAsync(
        $snapshot,$Choice.Slot,$Choice.Id,$riotProfile.Cancellation.Token)
    Set-ChampionPickerEnabled
}

function Set-ChampionPickerSpellRows($Options) {
    $state = $script:championPicker
    $state.SpellOptions = @{}
    $oldImages = $state.SpellImages
    $state.SpellImages = @{}
    $iconSize = [int][Math]::Round($spellRows[0].Caption.Height * .49)
    $spells = @(foreach ($option in $Options) {
        if (!$option -or $state.SpellOptions.ContainsKey($option.Id)) { continue }
        $state.SpellOptions[$option.Id] = $option
        if ($option.IconPng) {
            $stream = [IO.MemoryStream]::new($option.IconPng,$false)
            try {
                $original = [Drawing.Image]::FromStream($stream)
                try { $state.SpellImages[$option.Id] = [Drawing.Bitmap]::new($original,$iconSize,$iconSize) }
                finally { $original.Dispose() }
            } catch {
                Write-Verbose '소환사 주문 아이콘을 열지 못했어요.'
            } finally { $stream.Dispose() }
        }
        $option
    })
    $lines = [Math]::Max(1,[Math]::Ceiling($spells.Count / [double]$spellsPerLine))
    $gap = [Math]::Max(3,[int][Math]::Floor($spellTitle.Height / 7))
    $top = $spellTitle.Bottom + $gap
    $spellStatus.Visible = !$spells.Count

    foreach ($row in $spellRows) {
        $choices = $row.Choices
        $row.Caption.Visible = $choices.Visible = [bool]$spells.Count
        $choices.SuspendLayout()
        try {
            foreach ($old in @($choices.Controls)) {
                $pickerTips.SetToolTip($old,'')
                $old.Dispose()
            }
            $row.Caption.Top = $choices.Top = $top
            $choices.Height = [int](($row.Caption.Height + $gap) * $lines)
            $columnCount = [Math]::Max(1,[Math]::Min($spells.Count,$spellsPerLine))
            $width = [Math]::Min(68,[int][Math]::Floor($choices.ClientSize.Width / $columnCount)) - $gap
            foreach ($spell in $spells) {
                $button = New-Button $spell.Name 0 $width $false
                $button.Spell = $true
                $button.Height = $row.Caption.Height
                $button.Margin = [Windows.Forms.Padding]::new(0,0,$gap,$gap)
                $button.Font = $form.Font
                $button.Image = $state.SpellImages[$spell.Id]
                $button.Tag = @{ Slot=$row.Slot; Id=$spell.Id }
                $button.AccessibleName = "$($row.Key) $($spell.Name)"
                $pickerTips.SetToolTip($button,$spell.Name)
                $button.Add_Click({ param($sender,$eventArgs) Submit-ChampionPickerSpell $sender.Tag })
                $choices.Controls.Add($button)
            }
        } finally { $choices.ResumeLayout() }
        $top += $choices.Height + $gap
    }
    foreach ($image in $oldImages.Values) { $image.Dispose() }
    if (!$spells.Count) { $top = $spellStatus.Bottom }
    if ($spellPanel.Height -ne $top) {
        $spellPanel.Height = $top
        $state.Signature = ''
        if ($state.Snapshot -and $state.Snapshot.CanChooseSpells) {
            Set-ChampionPickerSnapshot $state.Snapshot $state.LastRead
        }
    }
}

function Update-ChampionPickerSpells([DateTime]$Now) {
    $state = $script:championPicker
    $snapshot = $state.Snapshot
    $key = if ($snapshot -and $snapshot.CanChooseSpells) { "$($snapshot.ProcessId):$($snapshot.GameId)" } else { '' }
    if ($state.SpellKey -cne $key) {
        $state.SpellKey = $key
        $state.SpellTask = $null
        $state.NextSpellRead = [DateTime]::MinValue
        $spellStatus.Text = '주문 목록 확인 중'
        Set-ChampionPickerSpellRows @()
    }
    if (!$key) { return }

    if ($state.SpellTask -and $state.SpellTask.IsCompleted) {
        try { $options = $state.SpellTask.GetAwaiter().GetResult() }
        catch { $options = @() }
        $state.SpellTask = $null
        if ($options) { Set-ChampionPickerSpellRows $options }
        else { $spellStatus.Text = '주문 목록은 롤에서 확인해 주세요.' }
    }
    if (!$state.SpellTask -and !$state.SpellOptions.Count -and $Now -ge $state.NextSpellRead -and $riotProfile.Cancellation) {
        $state.SpellTask = $liveChampion.Client.ReadSummonerSpellsAsync($snapshot,$riotProfile.Cancellation.Token)
        $state.NextSpellRead = $Now.AddSeconds(3)
    }
    if (!$state.ChangingSpell -and $state.LastRead -ne [DateTime]::MinValue) {
        foreach ($row in $spellRows) {
            $selected = if ($row.Slot -eq 1) { $snapshot.Spell1Id } else { $snapshot.Spell2Id }
            foreach ($button in $row.Choices.Controls) {
                $active = $button.Tag.Id -eq $selected
                $description = if ($active) { '선택됨' } else { '' }
                if ($button.AccessibleDescription -ceq $description) { continue }
                $button.AccessibleDescription = $description
                $button.Invalidate()
            }
        }
    }
}

function Set-ChampionPickerCards($Row, $Snapshot, $Catalog, [bool]$FromBench, $Ranks) {
    $Row.SuspendLayout()
    $scroll = -$Row.AutoScrollPosition.X
    $ids = @(if ($FromBench) { $Snapshot.Bench } else { $Snapshot.Candidates })
    # Preserve the order and mouse capture of surviving bench buttons. Append newcomers.
    $kept = @{}
    try {
        foreach ($button in @($Row.Controls)) {
            if ($FromBench -and $button.Tag.GameId -eq $Snapshot.GameId -and
                $button.Tag.ProcessId -eq $Snapshot.ProcessId -and $ids -contains $button.Tag.Id) {
                $kept[$button.Tag.Id] = $button
                continue
            }
            $pickerTips.SetToolTip($button,'')
            $button.Dispose()
        }
        $columns = if ($FromBench) { 10 } else { [Math]::Max(1,[Math]::Min($ids.Count,5)) }
        $width = [int][Math]::Floor(($Row.Width-8)/$columns)-6
        if ($FromBench) { $width = [Math]::Max(74,$width) }
        $size = if ($FromBench) { 40 } else { 96 }
        $height = if ($FromBench) { 86 } else { 218 }
        if ($FromBench) {
            $scrollBar = if (($width+5)*$ids.Count -gt $Row.Width) { [Windows.Forms.SystemInformation]::HorizontalScrollBarHeight } else { 0 }
            $Row.Height = $height + $scrollBar + 2
        }
        foreach ($id in $ids) {
            $champion = $Catalog.Champions[[string]$id]
            $name = if ($champion) { $champion.Name } else { "챔피언 $id" }
            $rank = if ($Ranks) { $Ranks[[string]$id] }
            $details = if ($rank) {
                ('{0}위 · 승률 {1:N1}%' -f $rank.rank, (100 * $rank.winRate)),
                ('{0:N0}경기' -f $rank.sampleCount)
            } else { '집계 없음' }
            $caption = (@($name) + @($details)) -join [Environment]::NewLine
            $button = $kept[$id]
            if (!$button) {
                $button = New-Button $caption 0 $width $false
                $button.Add_Click({ param($sender,$eventArgs) Submit-ChampionPicker $sender.Tag })
            } else {
                $button.Text = $caption
            }
            $button.Size = [Drawing.Size]::new($width,$height)
            $button.Margin = [Windows.Forms.Padding]::new(0,0,5,0)
            $button.ChampionName = $name
            $button.Candidate = !$FromBench
            $button.Bench = $FromBench
            $button.Current = $Snapshot.CurrentChampionId -eq $id
            $button.Rank = if ($rank) { '{0}위' -f $rank.rank } else { '—' }
            $button.Games = if ($rank) { '{0:N0}' -f $rank.sampleCount } else { '집계 없음' }
            $button.Rate = if ($rank) { '{0:N1}%' -f (100*$rank.winRate) } else { '—' }
            $button.Image = Get-ChampionPickerPortrait $champion $size
            if (!$FromBench -and $champion -and $champion.RiotId -match '^[A-Za-z0-9]+$') {
                $art = Join-Path $PSScriptRoot "champion-art/$($champion.RiotId).jpg"
                if ([IO.File]::Exists($art)) {
                    try { $button.Illustration = [Drawing.Image]::FromFile($art) }
                    catch { Write-Verbose '챔피언 초상화를 대신 표시합니다.' }
                }
            }
            $button.Tag = [pscustomobject]@{
                Id=$id; GameId=$Snapshot.GameId; ProcessId=$Snapshot.ProcessId; FromBench=$FromBench
            }
            $action = if ($FromBench) { "$name(으)로 교체" } else { "$name 선택" }
            $pickerTips.SetToolTip($button,($action + [Environment]::NewLine + $caption))
            $button.AccessibleName = $action
            $button.AccessibleDescription = $caption
            if (!$button.Parent) { $Row.Controls.Add($button) }
        }
    } finally { $Row.ResumeLayout() }
    if ($FromBench -and $scroll) { $Row.AutoScrollPosition = [Drawing.Point]::new($scroll,0) }
}

function Set-ChampionPickerTeam($Snapshot, $Catalog) {
    $teamCards.SuspendLayout()
    try {
        foreach ($card in @($teamCards.Controls)) {
            $pickerTips.SetToolTip($card,'')
            $card.Dispose()
        }
        $tileWidth = [Math]::Min(110,[int][Math]::Floor(($teamCards.Width-8)/5)-5)
        foreach ($slot in $Snapshot.Team) {
            $champion = $Catalog.Champions[[string]$slot.ChampionId]
            $name = if ($champion) { $champion.Name }
                elseif ($slot.ChampionId) { "챔피언 $($slot.ChampionId)" } else { '선택 중' }
            if ($slot.TradeId -ge 0) {
                $tradeCard = New-Button "$name ↔" 0 120 $false
                $tradeCard.Size = [Drawing.Size]::new($tileWidth,89)
                $tradeCard.Margin = [Windows.Forms.Padding]::new(0,0,5,0)
                $tradeCard.Font = New-Object Drawing.Font('Malgun Gothic', 9, [Drawing.FontStyle]::Bold)
                $tradeCard.BackColor = Color '#202F40'
                $tradeCard.FlatAppearance.BorderColor = Color '#50877E'
                $tradeCard.Image = Get-ChampionPickerPortrait $champion 49
                $tradeCard.ImageAlign = [Drawing.ContentAlignment]::MiddleCenter
                $tradeCard.TextAlign = [Drawing.ContentAlignment]::MiddleCenter
                $tradeCard.TextImageRelation = [Windows.Forms.TextImageRelation]::ImageAboveText
                $tradeCard.AutoEllipsis = $true
                $tradeCard.AccessibleName = "$name 교환 신청"
                $pickerTips.SetToolTip($tradeCard,$tradeCard.AccessibleName)
                $tradeCard.Tag = [pscustomobject]@{Snapshot=$Snapshot; Slot=$slot}
                $tradeCard.Add_Click({ param($sender,$eventArgs) Submit-ChampionTrade $sender.Tag })
                $teamCards.Controls.Add($tradeCard)
                continue
            }
            $card = [Windows.Forms.Panel]::new()
            $card.Size = [Drawing.Size]::new($tileWidth,89)
            $card.Margin = [Windows.Forms.Padding]::new(0,0,5,0)
            $card.BackColor = $form.BackColor
            $portrait = [Windows.Forms.PictureBox]::new()
            $portrait.SetBounds(([int](($tileWidth-49)/2)),4,49,49)
            $portrait.BackColor = Color '#172432'
            $portrait.Image = Get-ChampionPickerPortrait $champion 49
            $tint = if ($slot.ChampionId) { '#F2F7FA' } else { '#B4C6D7' }
            $label = New-Label $name 1 57 ($tileWidth-2) 28 10 $tint -Bold
            $label.TextAlign = [Drawing.ContentAlignment]::MiddleCenter
            $label.AutoEllipsis = $true
            $card.Controls.AddRange([Windows.Forms.Control[]]@($portrait,$label))
            if ($slot.IsSelf) {
                $selfBadge = New-Label '나' ([int](($tileWidth-49)/2)) 37 20 18 9 '#21170C' -Bold
                $selfBadge.BackColor = Color '#88E3C4'
                $selfBadge.TextAlign = [Drawing.ContentAlignment]::MiddleCenter
                $card.Controls.Add($selfBadge)
            }
            $teamCards.Controls.Add($card)
        }
    } finally { $teamCards.ResumeLayout() }
}

function Set-ChampionPickerSnapshot($Snapshot, [DateTime]$ReadStarted = [DateTime]::MinValue) {
    $state = $script:championPicker
    if ($Snapshot -and !$Snapshot.HasAramPicker -and ($state.GameId -le 0 -or $Snapshot.GameId -ne $state.GameId)) {
        $Snapshot = $null
    }
    $state.Snapshot = $Snapshot
    $state.LastRead = $ReadStarted
    if (!$Snapshot) {
        if ($pickerPanel.Visible) {
            $pickerPanel.Hide()
            $form.ClientSize = [Drawing.Size]::new($form.ClientSize.Width,$state.BaseHeight)
        }
        $state.Signature = ''
        $pickerCountdown.Text = ''
        return
    }

    $catalog = Get-ChampionSelectCatalog
    $id = [string]$Snapshot.CurrentChampionId
    $mine = $catalog.Champions[$id]
    if ($mine -and (!$script:activeChampion -or $script:activeChampion.Id -ne $id)) {
        Set-ChampionAugmentStats $mine $catalog.Augments 'auto'
    } elseif (!$mine -and $Snapshot.GameId -gt 0 -and $Snapshot.GameId -ne $state.GameId) {
        Clear-AutomaticChampion '새 경기 챔피언 확인 중'
    }
    $sameGame = $state.GameId -eq $Snapshot.GameId -and $state.ProcessId -eq $Snapshot.ProcessId
    $state.ProcessId = $Snapshot.ProcessId
    $state.GameId = $Snapshot.GameId
    $candidateIds = $Snapshot.Candidates -join ','
    $benchIds = ($Snapshot.Bench | Sort-Object) -join ','
    $teamSlots = ($Snapshot.Team | ForEach-Object { "$($_.CellId)=$($_.ChampionId)=$($_.IsSelf)=$($_.TradeId)" }) -join ','
    $standings = if ($Snapshot.Candidates.Count -or $Snapshot.Bench.Count) { Get-KitSnapshot }
    $ranks = if ($standings) { $standings.ChampionRanksById }
    $rankVersion = if ($standings -and $standings.ChampionRanksById.Count) {
        "$($standings.revision):$($standings.build)"
    }
    $signature = "$($Snapshot.ProcessId):$($Snapshot.GameId):${id}:${candidateIds}:${benchIds}:${teamSlots}:${rankVersion}:$($Snapshot.CanChooseSpells)"
    if ($signature -ceq $state.Signature) { return }
    $state.Signature = $signature

    $entering = !$sameGame -or !$pickerPanel.Visible
    $scroll = if ($sameGame) { $pickerContent.AutoScrollPosition } else { [Drawing.Point]::Empty }
    $pickerContent.AutoScrollPosition = [Drawing.Point]::Empty
    if (!$pickerPanel.Visible) { $state.BaseHeight = $form.ClientSize.Height }
    if (!$state.Task -and [DateTime]::UtcNow -ge $state.NoticeUntil) { $pickerNotice.Text = '' }
    $hasCandidates = $Snapshot.Candidates.Count -gt 0
    $hasTeam = $Snapshot.Team.Count -gt 0
    $candidateCards.Visible = $hasCandidates
    $benchState.Text = if ($hasCandidates) { '후보 선택 후 교체' } elseif (!$Snapshot.Bench.Count) { '대기석 비어 있음' } elseif ($Snapshot.CurrentChampionId -gt 0) { '대기석 교체 가능' } else { '' }
    $teamCards.Visible = $teamTitle.Visible = $hasTeam
    $spellPanel.Visible = $Snapshot.CanChooseSpells
    $benchState.Top = $benchTitle.Top = 86
    $benchCards.Top = 122
    if (!$sameGame) { $benchCards.AutoScrollPosition = [Drawing.Point]::Empty }
    Set-ChampionPickerCards $benchCards $Snapshot $catalog $true $ranks
    $pickerContent.Top = $benchCards.Bottom + 14
    $y = 0
    if ($hasCandidates) {
        $candidateCards.Top = $y
        $candidateCards.Height = 220 + $(if ($Snapshot.Candidates.Count -gt 5) { 18 } else { 0 })
        Set-ChampionPickerCards $candidateCards $Snapshot $catalog $false $ranks
        $y += $candidateCards.Height + 12
    }
    if ($hasTeam) {
        $teamTitle.Top = $y
        $teamCards.Width = if ($Snapshot.CanChooseSpells) { $halfWidth } else { $pickerWidth }
        $teamCards.Top = $y + 37
        $teamCards.Height = 99
        Set-ChampionPickerTeam $Snapshot $catalog
    }
    $spellPanel.Top = $y
    if ($Snapshot.CanChooseSpells) { $y = $spellPanel.Bottom }
    if ($hasTeam) { $y = [Math]::Max($y,$teamCards.Bottom) }
    $pickerItemBuilds.Panel.Top = $y + 16
    $y = $pickerItemBuilds.Panel.Bottom + 18
    $desktop = Get-DesignWorkingArea $form
    $chromeHeight = $form.Height - $form.ClientSize.Height
    # Only reposition on entry. Later changes scroll below the bench.
    $anchor = if ($entering) { $desktop.Top } else { [Math]::Max($desktop.Top,$form.Top) }
    $room = $desktop.Bottom - $anchor - $pickerPanel.Top - $chromeHeight - 16 - $pickerContent.Top
    $pickerContent.Height = [Math]::Min($y, [Math]::Max(80,$room))
    $pickerPanel.Height = $pickerContent.Bottom
    $form.ClientSize = [Drawing.Size]::new($form.ClientSize.Width,($pickerPanel.Bottom + 16))
    if ($entering -and $form.Bottom -gt $desktop.Bottom) { $form.Top = [Math]::Max($desktop.Top, $desktop.Bottom - $form.Height) }
    $pickerPanel.Show()
    $pickerContent.AutoScrollPosition = [Drawing.Point]::new(-$scroll.X,-$scroll.Y)
}

function Update-ChampionPicker {
    $state = $script:championPicker
    $now = [DateTime]::UtcNow
    if ($state.Task -and $state.Task.IsCompleted) {
        try {
            $sent = $state.Task.GetAwaiter().GetResult()
            $pickerNotice.Text = if ($state.ChangingSpell) {
                if ($sent) { '주문 변경 완료' } else { '주문을 바꿀 수 없어요' }
            } elseif ($state.Trading) {
                if ($sent) { '교환 신청 보냄' } else { '교환할 수 없는 상태예요' }
            } elseif ($sent) { '선택 전달 완료' } else { '선택 가능한 카드가 바뀌었어요' }
        } catch {
            $pickerNotice.Text = if ($state.ChangingSpell) { '롤에서 주문을 확인해 주세요' }
                elseif ($state.Trading) { '롤에서 교환 신청을 확인해 주세요' }
                else { '롤에서 선택을 확인해 주세요' }
        }
        $state.Task = $null
        $state.ChangingSpell = $false
        $state.NoticeUntil = $now.AddSeconds(3)
        $matchmaking.NextRead = $now
        $state.LastRead = [DateTime]::MinValue
    } elseif (!$state.Task -and $now -ge $state.NoticeUntil -and $pickerNotice.Text) {
        $pickerNotice.Text = ''
    }
    $countdown = if ($state.Snapshot) { $state.Snapshot.Countdown }
    if ($countdown) {
        $caption = if ($countdown.StartsGame) { '게임 시작까지' } else { '선택 시간' }
        $seconds = [int]$countdown.RemainingSeconds
        $pickerCountdown.AccessibleName = "$caption · ${seconds}초"
        $pickerCountdown.Text = if ($countdown.StartsGame) { "시작 · ${seconds}초" } else { '{0:00}:{1:00}' -f [int][Math]::Floor($seconds/60),($seconds%60) }
    } else {
        $pickerCountdown.Text = ''
    }
    Update-ChampionPickerSpells $now
    $snapshot = $state.Snapshot
    $pickerItemBuilds.Panel.Visible = [bool]$snapshot
    $championId = if ($snapshot -and $snapshot.CurrentChampionId -gt 0) { [string]$snapshot.CurrentChampionId } else { '' }
    Set-ItemBuildPanel $pickerItemBuilds $championId
    Set-ChampionPickerEnabled
}
