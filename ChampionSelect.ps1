Add-Type -Path (Join-Path $PSScriptRoot 'ChampionSelectVision.cs') -ReferencedAssemblies System.dll,System.Drawing.dll

$script:champSelect = @{
    Catalog=$null; Memo=@{}; LastScan=[DateTime]::MinValue
    LastVisible=[DateTime]::MinValue; Client=[Drawing.Rectangle]::Empty
    Candidate=''; Consecutive=0; SawGame=$false; LeftSelect=[DateTime]::MinValue
}

function Get-ChampionSelectCatalog {
    if ($script:champSelect.Catalog) { return $script:champSelect.Catalog }
    $path = Join-Path $PSScriptRoot 'champselect-ko.json'
    $bundle = Get-Content -LiteralPath $path -Raw -Encoding UTF8 | ConvertFrom-Json
    $champions = @{}
    $names = @{}
    $portraits = [ChampionPortraits]::new()
    foreach ($entry in $bundle.champions) {
        $champions[$entry.id] = @{ Id=$entry.id; Name=$entry.name; RiotId=$entry.riotId }
        foreach ($text in @($entry.name,$entry.title,$entry.riotId)) {
            $key = Normalize-Name $text
            if (!$key) { continue }
            if (!$names.ContainsKey($key)) { $names[$key] = $entry.id }
            elseif ($names[$key] -ne $entry.id) { $names[$key] = $null }
        }
        foreach ($profile in $entry.profiles) { $portraits.Add($entry.id,$profile) }
    }
    $script:champSelect.Catalog = @{
        Champions=$champions; Names=$names; Portraits=$portraits; Augments=$bundle.augments
        PickLabel=(Normalize-Name $bundle.pickLabel); BenchLabel=(Normalize-Name $bundle.benchLabel)
    }
    return $script:champSelect.Catalog
}

function New-ChampionSelectRect([Drawing.Size]$Size, [int]$X, [int]$Y, [int]$W, [int]$H) {
    [Drawing.Rectangle]::new(
        [int][Math]::Round($X*$Size.Width/1920), [int][Math]::Round($Y*$Size.Height/1080),
        [int][Math]::Round($W*$Size.Width/1920), [int][Math]::Round($H*$Size.Height/1080))
}

function Read-ChampionSelectText($Frame, [Drawing.Rectangle]$Area, [int]$Scale = 2) {
    # Windows OCR limits the width and height of the input bitmap.
    if ($Area.Width * $Scale -gt 2400) { $Scale = 1 }
    $image = [AugmentWindow]::TitleImage($Frame,$Area,$scale)
    try { (Read-CardText $image) -join '' } finally { $image.Dispose() }
}

function Test-ChampionSelectMarker($Frame, [Drawing.Rectangle]$Area, [string]$Label) {
    foreach ($scale in 2,3) {
        $text = Normalize-Name (Read-ChampionSelectText $Frame $Area $scale)
        if ($text.Contains($Label)) { return $true }
        if ($Label -eq '사용가능한챔피언' -and $text -match '사용가능한[가-힣]피언') { return $true }
    }
    return $false
}

function Get-ChampionSelectMemo($Frame, [Drawing.Rectangle]$Area, [string]$Key, [scriptblock]$Read) {
    $hash = [ChampionPortraits]::Signature($Frame,$Area)
    $saved = $script:champSelect.Memo[$Key]
    if ($saved -and $saved.Hash -eq $hash) { return $saved.Value }
    $value = & $Read
    $script:champSelect.Memo[$Key] = @{ Hash=$hash; Value=$value }
    return $value
}

function Read-ChampionSelectCardIds($Frame, $Catalog, [Drawing.Rectangle]$Band) {
    $scale = if ($Band.Width -lt 1200) { 2 } else { 1 }
    $image = [AugmentWindow]::TitleImage($Frame,$Band,$scale)
    try { $words = @(Read-CardText $image -Words | Sort-Object { $_.Box.X }) }
    finally { $image.Dispose() }
    if (!$words.Count) { return }

    $text = ''
    $right = 0.0
    $gap = $Frame.Width * .044 * $scale
    foreach ($word in $words) {
        if ($text -and $word.Box.X - $right -gt $gap) {
            $id = $Catalog.Names[(Normalize-Name $text)]
            if ($id) { $id }
            $text = ''
        }
        $text += $word.Text
        $right = $word.Box.X + $word.Box.Width
    }
    if ($text) {
        $id = $Catalog.Names[(Normalize-Name $text)]
        if ($id) { $id }
    }
}

function Get-ChampionSelectMarkers([Drawing.Bitmap]$Frame, [Drawing.Size]$Canvas, $Catalog) {
    $header = New-ChampionSelectRect $Canvas 530 144 860 105
    $benchHeader = New-ChampionSelectRect $Canvas 125 12 390 72
    @{
        Cards=(Get-ChampionSelectMemo $Frame $header 'pick-marker' { Test-ChampionSelectMarker $Frame $header $Catalog.PickLabel })
        Bench=(Get-ChampionSelectMemo $Frame $benchHeader 'bench-marker' { Test-ChampionSelectMarker $Frame $benchHeader $Catalog.BenchLabel })
    }
}

function Read-ChampionSelectFrame([Drawing.Bitmap]$Frame, $Catalog, $Markers = $null) {
    $canvas = $Frame.Size
    if (!$Markers) { $Markers = Get-ChampionSelectMarkers $Frame $canvas $Catalog }
    if (!$Markers.Bench) {
        if (!$Markers.Cards) { return }
        $band = New-ChampionSelectRect $canvas 388 580 1144 122
        $cards = @(Get-ChampionSelectMemo $Frame $band 'card-titles' { @(Read-ChampionSelectCardIds $Frame $Catalog $band) })
        if ($cards.Count -ge 2) { return @{ HasBench=$false; Mine=$null } }
        return
    }

    $gold = @(for ($i = 0; $i -lt 5; $i++) {
        $area = New-ChampionSelectRect $canvas 180 (169+120*$i) 180 38
        @{ Index=$i; Area=$area; Weight=[ChampionPortraits]::GoldText($Frame,$area) }
    })
    $gold = @($gold | Sort-Object { -$_.Weight })
    if ($gold[0].Weight -lt .020 -or $gold[0].Weight - $gold[1].Weight -lt .006) {
        return @{ HasBench=$true; Mine=$null }
    }
    $self = $gold[0]
    $wide = New-ChampionSelectRect $canvas 180 (169+120*$self.Index) 238 38
    $mine = Get-ChampionSelectMemo $Frame $wide "self-$($self.Index)" {
        foreach ($area in $self.Area,$wide) {
            foreach ($scale in 2,3,4) {
                $id = $Catalog.Names[(Normalize-Name (Read-ChampionSelectText $Frame $area $scale))]
                if ($id) { return $id }
            }
        }
    }
    if (!$mine) {
        $portrait = New-ChampionSelectRect $canvas 85 (160+120*$self.Index) 86 86
        $mine = Get-ChampionSelectMemo $Frame $portrait "self-portrait-$($self.Index)" {
            $Catalog.Portraits.Identify($Frame,$portrait)
        }
    }
    if ($mine) {
        for ($i = 0; $i -lt 10; $i++) {
            $area = New-ChampionSelectRect $canvas (528 + 88*$i) 16 72 72
            $id = Get-ChampionSelectMemo $Frame $area "bench-$i" { $Catalog.Portraits.Identify($Frame,$area) }
            if ($id -eq $mine) { $mine = $null; break }
        }
    }
    return @{ HasBench=$true; Mine=$mine }
}

function Clear-AutomaticChampion([string]$Message) {
    if (!$script:activeChampion -or $script:activeChampion.Source -ne 'auto') { return }
    $script:activeChampion = $null
    $championInput.Clear()
    $status.Text = $Message
    Update-KitSourceLabel
}

function Update-ChampionSelectChoice([string]$Id, $Catalog, [bool]$HasBench = $true) {
    $state = $script:champSelect
    if ($state.Candidate -eq $Id) { $state.Consecutive++ }
    else { $state.Candidate=$Id; $state.Consecutive=1 }
    if (!$Id) {
        if ($HasBench -and $state.Consecutive -ge 3) {
            Clear-AutomaticChampion '선택한 챔피언을 다시 확인하는 중'
        }
        return
    }
    if ($state.Consecutive -lt 2 -or !$Catalog.Champions[$Id]) { return }
    if ($script:activeChampion -and $script:activeChampion.Id -eq $Id) { return }
    Set-ChampionAugmentStats $Catalog.Champions[$Id] $Catalog.Augments 'auto'
}

function Update-ChampionSelect {
    if ($script:championPicker.Snapshot) {
        $monitorStatus.Text = '챔피언 선택 화면 감지'
        return
    }
    $state = $script:champSelect
    $client = [AugmentWindow]::ForegroundClientArea()
    if ($client.IsEmpty -or [AugmentWindow]::GameWindowExists()) {
        $monitorStatus.Text = '자동 감지 켜짐 · 롤 화면 대기 중'
        return
    }
    if ($state.SawGame) {
        Clear-AutomaticChampion '다음 챔피언 선택 대기 중'
        $state.SawGame = $false
    }
    $now = [DateTime]::UtcNow
    $interval = if ($state.LastVisible -eq $state.LastScan -and $state.LastScan -ne [DateTime]::MinValue) { 650 } else { 950 }
    if (($now - $state.LastScan).TotalMilliseconds -lt $interval -and $client -eq $state.Client) { return }
    $state.LastScan = $now
    if ($client -ne $state.Client) {
        $state.Memo.Clear()
        $state.Client = $client
    }
    $catalog = Get-ChampionSelectCatalog
    $top = [Drawing.Rectangle]::new($client.X,$client.Y,$client.Width,[int][Math]::Ceiling($client.Height*.24))
    $frame = [AugmentWindow]::CaptureRegion($top)
    try { $markers = Get-ChampionSelectMarkers $frame $client.Size $catalog } finally { $frame.Dispose() }
    $scene = $null
    if ($markers.Cards -or $markers.Bench) {
        $frame = [AugmentWindow]::CaptureRegion($client)
        try { $scene = Read-ChampionSelectFrame $frame $catalog $markers } finally { $frame.Dispose() }
    }
    if (!$scene) {
        $state.Candidate = ''
        $state.Consecutive = 0
        if ($state.LeftSelect -eq [DateTime]::MinValue) { $state.LeftSelect = $now }
        $monitorStatus.Text = '롤 클라이언트 감지 · 챔피언 선택 대기 중'
        return
    }
    if (($now - $state.LastVisible).TotalSeconds -gt 100 -or
        ($state.LeftSelect -ne [DateTime]::MinValue -and ($now - $state.LeftSelect).TotalSeconds -gt 8)) {
        Clear-AutomaticChampion '새 경기 챔피언 확인 중'
        $state.Candidate = ''
        $state.Consecutive = 0
    }
    $state.LastVisible = $now
    $state.LeftSelect = [DateTime]::MinValue
    $monitorStatus.Text = '챔피언 선택 화면 감지'
    Update-ChampionSelectChoice $scene.Mine $catalog $scene.HasBench
}
