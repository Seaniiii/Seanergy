$script:championPicker = @{
    Snapshot=$null; Signature=''; GameId=0; LastRead=[DateTime]::MinValue
    Task=$null; Trading=$null; ChangingSpell=$false; NoticeUntil=[DateTime]::MinValue
    SpellKey=''; SpellTask=$null; SpellOptions=@{}; SpellImages=@{}; NextSpellRead=[DateTime]::MinValue
    BaseHeight=$form.ClientSize.Height; Portraits=@{}
}

$pickerPanel = [Windows.Forms.Panel]::new()
$pickerPanel.SetBounds(24,277,682,0)
$pickerPanel.BackColor = Color '#152331'
$pickerPanel.AutoScroll = $true
$pickerPanel.Visible = $false
$homePanel.Controls.Add($pickerPanel)

$pickerTitle = New-Label '' 16 17 216 28 13 '#F0CE88' -Bold
$pickerNotice = New-Label '' 235 22 182 24 9 '#F0CE88'
$pickerNotice.TextAlign = [Drawing.ContentAlignment]::MiddleRight
$pickerCountdown = New-Label '' 426 13 234 37 13 '#F0CE88' -Bold
$pickerCountdown.TextAlign = [Drawing.ContentAlignment]::MiddleRight
$benchTitle = New-Label '대기석' 16 0 200 28 12 '#F0CE88' -Bold
$teamTitle = New-Label '우리 팀' 16 0 200 28 12 '#F0CE88' -Bold
$spellPanel = [Windows.Forms.Panel]::new()
$spellPanel.SetBounds(16,51,644,171)
$spellPanel.BackColor = Color '#1D2E3E'
$spellPanel.Visible = $false
$spellTitle = New-Label '소환사 주문' 9 1 150 26 10 '#F0CE88' -Bold
$spellPanel.Controls.Add($spellTitle)
$spellsPerLine = 8
$spellRows = @(for ($slot = 1; $slot -le 2; $slot++) {
    $top = 31 + 69 * ($slot - 1)
    $key = if ($slot -eq 1) { 'D' } else { 'F' }
    $caption = New-Label $key 9 $top 24 66 10 '#BBD0DC' -Bold
    $caption.TextAlign = [Drawing.ContentAlignment]::MiddleCenter
    $choices = [Windows.Forms.FlowLayoutPanel]::new()
    $choices.SetBounds(38,$top,596,69)
    $choices.WrapContents = $true
    $choices.AccessibleName = "$key 소환사 주문"
    $spellPanel.Controls.AddRange([Windows.Forms.Control[]]@($caption,$choices))
    @{ Slot=$slot; Key=$key; Caption=$caption; Choices=$choices }
})
$candidateCards = [Windows.Forms.FlowLayoutPanel]::new()
$benchCards = [Windows.Forms.FlowLayoutPanel]::new()
$teamCards = [Windows.Forms.FlowLayoutPanel]::new()
foreach ($row in @($candidateCards,$benchCards,$teamCards)) {
    $row.Left = 16
    $row.Width = 644
    $row.WrapContents = $false
    $row.AutoScroll = $true
}
$benchCards.WrapContents = $true
$pickerPanel.Controls.AddRange([Windows.Forms.Control[]]@(
    $pickerTitle,$pickerNotice,$pickerCountdown,$spellPanel,$benchTitle,$candidateCards,$benchCards,$teamTitle,$teamCards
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

    foreach ($row in $spellRows) {
        $choices = $row.Choices
        $choices.SuspendLayout()
        try {
            foreach ($old in @($choices.Controls)) {
                $pickerTips.SetToolTip($old,'')
                $old.Dispose()
            }
            $row.Caption.Top = $choices.Top = $top
            $choices.Height = [int](($row.Caption.Height + $gap) * $lines)
            $width = [int][Math]::Floor($choices.ClientSize.Width / $spellsPerLine) - $gap
            foreach ($spell in $spells) {
                $button = New-Button $spell.Name 0 $width $false
                $button.Height = $row.Caption.Height
                $button.Margin = [Windows.Forms.Padding]::new(0,0,$gap,$gap)
                $button.Font = $spellTitle.Font
                $button.Image = $state.SpellImages[$spell.Id]
                $button.TextImageRelation = [Windows.Forms.TextImageRelation]::ImageAboveText
                $button.ImageAlign = [Drawing.ContentAlignment]::MiddleCenter
                $button.TextAlign = [Drawing.ContentAlignment]::MiddleCenter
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
        Set-ChampionPickerSpellRows @()
    }
    if (!$key) { return }

    if ($state.SpellTask -and $state.SpellTask.IsCompleted) {
        try { $options = $state.SpellTask.GetAwaiter().GetResult() }
        catch { $options = @() }
        $state.SpellTask = $null
        if ($options) { Set-ChampionPickerSpellRows $options }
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
                $button.BackColor = if ($active) { Color '#82E6C5' } else { Color '#152331' }
                $button.ForeColor = if ($active) { Color '#102422' } else { Color '#E7F2F6' }
                $button.FlatAppearance.BorderColor = if ($active) { Color '#82E6C5' } else { Color '#365064' }
                $button.AccessibleDescription = $description
            }
        }
    }
}

function Set-ChampionPickerCards($Row, $Snapshot, $Catalog, [bool]$FromBench, $Ranks) {
    $Row.SuspendLayout()
    try {
        foreach ($button in @($Row.Controls)) {
            $pickerTips.SetToolTip($button,'')
            $button.Dispose()
        }
        $ids = @(if ($FromBench) { $Snapshot.Bench } else { $Snapshot.Candidates })
        $width = if ($FromBench) { 120 } else {
            [Math]::Min(205,[Math]::Floor(($Row.Width - 12) / [Math]::Min($ids.Count,5)) - 5)
        }
        $size = if ($FromBench) { 44 } else { 76 }
        $height = if ($FromBench) { 104 } else { 158 }
        foreach ($id in $ids) {
            $champion = $Catalog.Champions[[string]$id]
            $name = if ($champion) { $champion.Name } else { "챔피언 $id" }
            $rank = if ($Ranks) { $Ranks[[string]$id] }
            $details = if ($rank) {
                ('{0}위 · 승률 {1:N1}%' -f $rank.rank, (100 * $rank.winRate)),
                ('{0:N0}경기' -f $rank.sampleCount)
            } else { '집계 없음' }
            $caption = (@($name) + @($details)) -join [Environment]::NewLine
            $button = New-Button $caption 0 $width $false
            $button.Size = [Drawing.Size]::new($width,$height)
            $button.Margin = [Windows.Forms.Padding]::new(0,0,5,$(if ($FromBench) { 5 } else { 0 }))
            $button.Font = New-Object Drawing.Font('Malgun Gothic', $(if ($FromBench) { 8 } else { 10 }), [Drawing.FontStyle]::Bold)
            $button.BackColor = Color '#202F40'
            $button.FlatAppearance.MouseOverBackColor = Color '#30435A'
            $button.FlatAppearance.BorderColor = Color '#536378'
            $button.Image = Get-ChampionPickerPortrait $champion $size
            $button.ImageAlign = [Drawing.ContentAlignment]::MiddleCenter
            $button.TextAlign = [Drawing.ContentAlignment]::MiddleCenter
            $button.TextImageRelation = [Windows.Forms.TextImageRelation]::ImageAboveText
            $button.AutoEllipsis = $true
            $button.UseMnemonic = $false
            $button.Tag = [pscustomobject]@{
                Id=$id; GameId=$Snapshot.GameId; ProcessId=$Snapshot.ProcessId; FromBench=$FromBench
            }
            $action = if ($FromBench) { "$name(으)로 교체" } else { "$name 선택" }
            $pickerTips.SetToolTip($button,$action)
            $button.AccessibleName = $action
            $button.Add_Click({ param($sender,$eventArgs) Submit-ChampionPicker $sender.Tag })
            $Row.Controls.Add($button)
        }
    } finally { $Row.ResumeLayout() }
}

function Set-ChampionPickerTeam($Snapshot, $Catalog) {
    $teamCards.SuspendLayout()
    try {
        foreach ($card in @($teamCards.Controls)) {
            $pickerTips.SetToolTip($card,'')
            $card.Dispose()
        }
        foreach ($slot in $Snapshot.Team) {
            $champion = $Catalog.Champions[[string]$slot.ChampionId]
            $name = if ($champion) { $champion.Name }
                elseif ($slot.ChampionId) { "챔피언 $($slot.ChampionId)" } else { '선택 중' }
            if ($slot.TradeId -ge 0) {
                $tradeCard = New-Button "$name ↔" 0 120 $false
                $tradeCard.Size = [Drawing.Size]::new(120,76)
                $tradeCard.Margin = [Windows.Forms.Padding]::new(0,0,5,0)
                $tradeCard.Font = New-Object Drawing.Font('Malgun Gothic', 9, [Drawing.FontStyle]::Bold)
                $tradeCard.BackColor = Color '#202F40'
                $tradeCard.FlatAppearance.BorderColor = Color '#50877E'
                $tradeCard.Image = Get-ChampionPickerPortrait $champion 42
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
            $card.Size = [Drawing.Size]::new(120,76)
            $card.Margin = [Windows.Forms.Padding]::new(0,0,5,0)
            $card.BackColor = if ($slot.IsSelf) { Color '#38312A' } else { Color '#202F40' }
            $portrait = [Windows.Forms.PictureBox]::new()
            $portrait.SetBounds(39,6,42,42)
            $portrait.BackColor = Color '#172432'
            $portrait.Image = Get-ChampionPickerPortrait $champion 42
            $tint = if ($slot.ChampionId) { '#F2F7FA' } else { '#B4C6D7' }
            $label = New-Label $name 2 51 116 21 9 $tint -Bold
            $label.TextAlign = [Drawing.ContentAlignment]::MiddleCenter
            $label.AutoEllipsis = $true
            $card.Controls.AddRange([Windows.Forms.Control[]]@($portrait,$label))
            if ($slot.IsSelf) {
                $selfBadge = New-Label '나' 94 6 19 18 8 '#21170C' -Bold
                $selfBadge.BackColor = Color '#F0CE88'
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
    $sameGame = $state.GameId -eq $Snapshot.GameId
    $state.GameId = $Snapshot.GameId
    $candidateIds = $Snapshot.Candidates -join ','
    $benchIds = $Snapshot.Bench -join ','
    $teamSlots = ($Snapshot.Team | ForEach-Object { "$($_.CellId)=$($_.ChampionId)=$($_.IsSelf)=$($_.TradeId)" }) -join ','
    $standings = if ($Snapshot.Candidates.Count -or $Snapshot.Bench.Count) { Get-KitSnapshot }
    $ranks = if ($standings) { $standings.ChampionRanksById }
    $rankVersion = if ($standings -and $standings.ChampionRanksById.Count) {
        "$($standings.revision):$($standings.build)"
    }
    $signature = "$($Snapshot.ProcessId):$($Snapshot.GameId):${id}:${candidateIds}:${benchIds}:${teamSlots}:${rankVersion}:$($Snapshot.CanChooseSpells)"
    if ($signature -ceq $state.Signature) { return }
    $state.Signature = $signature

    $scroll = if ($sameGame) { $pickerPanel.AutoScrollPosition } else { [Drawing.Point]::Empty }
    $pickerPanel.AutoScrollPosition = [Drawing.Point]::Empty
    if (!$pickerPanel.Visible) { $state.BaseHeight = $form.ClientSize.Height }
    if (!$state.Task -and [DateTime]::UtcNow -ge $state.NoticeUntil) { $pickerNotice.Text = '' }
    $hasCandidates = $Snapshot.Candidates.Count -gt 0
    $hasBench = $Snapshot.Bench.Count -gt 0
    $hasTeam = $Snapshot.Team.Count -gt 0
    $pickerTitle.Text = if ($hasCandidates) { '후보 챔피언' } elseif ($hasBench) { '대기석' }
        elseif ($hasTeam) { '우리 팀' } else { '챔피언 선택' }
    $candidateCards.Visible = $hasCandidates
    $benchCards.Visible = $hasBench
    $benchTitle.Visible = $hasCandidates -and $hasBench
    $teamCards.Visible = $hasTeam
    $teamTitle.Visible = $hasTeam -and ($hasCandidates -or $hasBench)
    $spellPanel.Visible = $Snapshot.CanChooseSpells
    $y = if ($Snapshot.CanChooseSpells) { $spellPanel.Bottom + 8 } else { 56 }
    if ($hasCandidates) {
        $candidateCards.Top = $y
        $candidateCards.Height = 160 + $(if ($Snapshot.Candidates.Count -gt 5) { 18 } else { 0 })
        Set-ChampionPickerCards $candidateCards $Snapshot $catalog $false $ranks
        $y += $candidateCards.Height + 12
    }
    if ($hasBench) {
        if ($hasCandidates) {
            $benchTitle.Top = $y
            $y += $benchTitle.Height
        }
        $benchCards.Top = $y
        $benchRows = [Math]::Ceiling([Math]::Min(10,$Snapshot.Bench.Count) / 5.0)
        $benchCards.Height = 109 * $benchRows
        Set-ChampionPickerCards $benchCards $Snapshot $catalog $true $ranks
        $y += $benchCards.Height + 12
    }
    if ($hasTeam) {
        if ($hasCandidates -or $hasBench) {
            $teamTitle.Top = $y
            $y += $teamTitle.Height
        }
        $teamCards.Top = $y
        $teamCards.Height = 80
        Set-ChampionPickerTeam $Snapshot $catalog
        $y += $teamCards.Height + 12
    }
    $desktop = [Windows.Forms.Screen]::FromControl($form).WorkingArea
    $chromeHeight = $form.Height - $form.ClientSize.Height
    $pickerPanel.Height = [Math]::Min($y, [Math]::Max(100,($desktop.Height - $pickerPanel.Top - $chromeHeight - 16)))
    $form.ClientSize = [Drawing.Size]::new($form.ClientSize.Width,($pickerPanel.Bottom + 16))
    if ($form.Bottom -gt $desktop.Bottom) { $form.Top = [Math]::Max($desktop.Top, $desktop.Bottom - $form.Height) }
    $pickerPanel.Show()
    $pickerPanel.AutoScrollPosition = [Drawing.Point]::new(-$scroll.X,-$scroll.Y)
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
        $pickerCountdown.Text = "$caption · $($countdown.RemainingSeconds)초"
    } else {
        $pickerCountdown.Text = ''
    }
    Update-ChampionPickerSpells $now
    Set-ChampionPickerEnabled
}
