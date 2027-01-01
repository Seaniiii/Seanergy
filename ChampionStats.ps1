$lowSampleThreshold = 3000
$script:kitSnapshots = @{}
$kitCacheFolder = $null
$localAppData = [Environment]::GetFolderPath([Environment+SpecialFolder]::LocalApplicationData)
if (!$SelfTest -and $localAppData) { $kitCacheFolder = Join-Path $localAppData 'AugmentLens\aramkit' }

function Get-KitValue($Object, [string]$Key) {
    if (!$Object) { return $null }
    $entry = $Object.PSObject.Properties[$Key]
    if ($entry) { return $entry.Value }
}

function New-KitAugmentNameIndex($Catalog, $LocalEntries) {
    $names = @{}
    $slugs = @{}
    foreach ($property in $Catalog.PSObject.Properties) {
        $record = $property.Value
        $key = Normalize-CardName (Get-KitValue $record 'name')
        if (!$key) { continue }
        $slug = Get-KitValue $record 'slug'
        $record = @{ id=$property.Name; name=$record.name; rarity=$record.rarity; icon=(Get-KitValue $record 'icon') }
        if ($names.ContainsKey($key)) { $names[$key] = $null } else { $names[$key] = $record }
        if ($slug) {
            if ($slugs.ContainsKey($slug)) { $slugs[$slug] = $null } else { $slugs[$slug] = $record }
        }
    }
    foreach ($key in $LocalEntries.Keys) {
        if ($names.ContainsKey($key)) { continue }
        $slug = $LocalEntries[$key].slug
        if ($slug -and $slugs[$slug]) { $names[$key] = $slugs[$slug] }
    }
    return $names
}


function Format-StatsRate($Rate, $Sample) {
    $percent = if ($null -eq $Rate) { '—' } else { '{0:P2}' -f $Rate }
    if ($null -eq $Sample) { return $percent }
    $warning = if ($Sample -lt $lowSampleThreshold) { '⚠ ' } else { '' }
    return '{0} ({1}{2:N0}게임)' -f $percent,$warning,$Sample
}

function Test-SameKitRelease($First, $Second) {
    return $First -and $Second -and $First.patch -eq $Second.patch -and
        $First.revision -eq $Second.revision -and $First.build -eq $Second.build
}

function Format-KitSource($Snapshot, $Catalog) {
    if (!$Snapshot) { return 'ARAMKit 전체 구간 · 데이터 확인 중' }
    $matches = Get-KitValue $Snapshot 'allMatches'
    if (!$matches -and (Test-SameKitRelease $Snapshot $Catalog)) {
        $matches = Get-KitValue $Catalog 'allMatches'
    }
    $label = "ARAMKit 전체 구간 · v$($Snapshot.patch) 패치"
    if ($matches) { $label += ' · 분석 {0:N0}경기' -f $matches }
    return $label
}

function Test-KitItemNames($Names, [int]$Minimum) {
    return $Names -is [array] -and $Names.Count -ge $Minimum -and $Names.Count -le 3 -and
        !@($Names | Where-Object { $_ -isnot [string] -or $_ -notmatch '^[^\r\n]{1,100}$' }).Count
}

function Test-KitItemIds($Ids, [int]$Count) {
    return $Ids -is [array] -and $Ids.Count -eq $Count -and
        !@($Ids | Where-Object { $_ -isnot [string] -or $_ -notmatch '^[1-9][0-9]{0,6}$' }).Count
}

function Test-KitSkillOrder($Skill) {
    $order = Get-KitValue $Skill 'order'
    $sample = Get-KitValue $Skill 'sampleCount'
    if ($order -isnot [string] -or $order -cnotmatch '^[QWER](?:>[QWER]){2,3}$' -or
        ($sample -isnot [int] -and $sample -isnot [long]) -or $sample -le 0) { return $false }

    $keys = $order -split '>'
    return @($keys | Select-Object -Unique).Count -eq $keys.Count
}

function Read-KitSnapshot([string]$Json, [string]$Key) {
    $data = ConvertFrom-Json -InputObject $Json
    if ($data.source -ne 'ARAMKit' -or $data.patch -notmatch '^\d{1,3}\.\d{1,3}$' -or
        $data.revision -notmatch ('^data/' + [regex]::Escape($data.patch) + '-\d{8}-[a-f0-9]{6,64}$') -or
        $data.build -le 0 -or $data.rows -isnot [array] -or !$data.rows.Count -or $data.rows.Count -gt 1500 -or
        ($Key -eq 'catalog' -and $data.names -isnot [pscustomobject]) -or
        ($Key -ne 'catalog' -and $data.championId -ne $Key)) {
        throw 'ARAMKit 통계 파일을 읽을 수 없어요.'
    }
    $matches = Get-KitValue $data 'allMatches'
    if ($null -ne $matches -and (($matches -isnot [int] -and $matches -isnot [long]) -or $matches -le 0)) {
        throw 'ARAMKit 분석 경기 수가 올바르지 않아요.'
    }
    $byId = @{}
    foreach ($row in $data.rows) {
        if ($row.id -notmatch '^[1-9]\d{0,9}$' -or $byId.ContainsKey([string]$row.id) -or $row.sampleCount -le 0 -or
            $null -eq $row.winRate -or $row.winRate -lt 0 -or $row.winRate -gt 1 -or
            $null -eq $row.pickRate -or $row.pickRate -lt 0 -or $row.pickRate -gt 1) {
            throw 'ARAMKit 증강 통계가 올바르지 않아요.'
        }
        $byId[[string]$row.id] = $row
    }
    $championRanksById = @{}
    $championRanks = Get-KitValue $data 'championRanks'
    if ($null -ne $championRanks) {
        if ($data.championRanks -isnot [array] -or $data.championRanks.Count -gt 600) {
            throw 'ARAMKit 챔피언 순위 데이터가 올바르지 않아요.'
        }
        foreach ($row in $data.championRanks) {
            if ($row.id -notmatch '^[1-9]\d{0,4}$' -or $championRanksById.ContainsKey([string]$row.id) -or
                $row.rank -lt 1 -or $row.rank -gt $data.championRanks.Count -or $row.sampleCount -lt 1 -or
                $null -eq $row.winRate -or $row.winRate -lt 0 -or $row.winRate -gt 1) {
                throw 'ARAMKit 챔피언 순위 데이터가 올바르지 않아요.'
            }
            $championRanksById[[string]$row.id] = $row
        }
    }
    $data | Add-Member -NotePropertyName ById -NotePropertyValue $byId
    $data | Add-Member -NotePropertyName ChampionRanksById -NotePropertyValue $championRanksById
    # Build metadata is optional. A malformed build must not invalidate the augment snapshot.
    $hasBuildSchema = (Get-KitValue $data 'itemBuildSchema') -eq 1
    $hasItemBuilds = $data.PSObject.Properties['itemBuilds'] -and $data.itemBuilds -is [array] -and
        $data.itemBuilds.Count -le 3 -and ($data.itemBuilds.Count -gt 0 -or $hasBuildSchema)
    $hasItemBuildDetails = $hasItemBuilds
    $hasItemBuildIds = $hasItemBuilds -and $hasBuildSchema
    $hasItemBuildRateData = $hasItemBuilds
    if ($hasItemBuilds) {
        foreach ($build in $data.itemBuilds) {
            $sample = Get-KitValue $build 'sampleCount'
            if (($sample -isnot [int] -and $sample -isnot [long]) -or $sample -le 0 -or
                !$build.PSObject.Properties['items'] -or !(Test-KitItemNames $build.items 3)) {
                $hasItemBuilds = $false
                break
            }
            if (!$build.PSObject.Properties['laterItems'] -or !(Test-KitItemNames $build.laterItems 0)) {
                $hasItemBuildDetails = $false
            }
            # A null rate means ARAMKit had no valid value. Older caches omit the field entirely.
            if (!$build.PSObject.Properties['winRate']) { $hasItemBuildRateData = $false }
            if ($hasItemBuildIds -and (!$hasItemBuildDetails -or !$build.PSObject.Properties['itemIds'] -or
                !(Test-KitItemIds $build.itemIds 3) -or !$build.PSObject.Properties['laterItemIds'] -or
                !(Test-KitItemIds $build.laterItemIds $build.laterItems.Count))) {
                $hasItemBuildIds = $false
            }
        }
    }
    $data | Add-Member -NotePropertyName HasItemBuilds -NotePropertyValue ([bool]$hasItemBuilds)
    $data | Add-Member -NotePropertyName HasItemBuildDetails -NotePropertyValue ($hasItemBuilds -and $hasItemBuildDetails)
    $data | Add-Member -NotePropertyName HasItemBuildIds -NotePropertyValue ($hasItemBuilds -and $hasItemBuildIds)
    $data | Add-Member -NotePropertyName HasItemBuildRateData -NotePropertyValue ($hasItemBuildIds -and $hasItemBuildRateData)
    $hasSkillOrderData = $data.PSObject.Properties['skillOrders'] -and $data.skillOrders -is [array] -and
        $data.skillOrders.Count -le 2 -and !@($data.skillOrders | Where-Object { !(Test-KitSkillOrder $_) }).Count
    if ($hasSkillOrderData) {
        $hasSkillOrderData = @($data.skillOrders | Select-Object -ExpandProperty order -Unique).Count -eq $data.skillOrders.Count
    }
    $skillOptions = @(if ($hasSkillOrderData) { $data.skillOrders }
        else {
            $legacySkill = Get-KitValue $data 'skillOrder'
            if (Test-KitSkillOrder $legacySkill) { $legacySkill }
        })
    $data | Add-Member -NotePropertyName HasSkillOrderData -NotePropertyValue $hasSkillOrderData
    $data | Add-Member -NotePropertyName SkillOrderOptions -NotePropertyValue $skillOptions
    $hasIcons = $Key -eq 'catalog' -and [bool]($data.names.PSObject.Properties |
        Where-Object { Get-KitValue $_.Value 'icon' } | Select-Object -First 1)
    $data | Add-Member -NotePropertyName HasAugmentIconMetadata -NotePropertyValue $hasIcons
    return $data
}

function Test-NewerKitSnapshot($Candidate, $Current) {
    if (!$Current) { return $true }
    if ([version]$Candidate.patch -lt [version]$Current.patch) { return $false }
    if ($Candidate.build -gt $Current.build) { return $true }
    if ($Candidate.build -ne $Current.build -or $Candidate.revision -ne $Current.revision) { return $false }

    $addedMetadata = $false
    foreach ($field in 'allMatches','ChampionRanksById','HasAugmentIconMetadata','HasItemBuilds','HasItemBuildDetails','HasItemBuildIds','HasItemBuildRateData','HasSkillOrderData') {
        $previous = Get-KitValue $Current $field
        $updated = Get-KitValue $Candidate $field
        if ($previous -and !$updated) { return $false }
        if ($updated -and !$previous) { $addedMetadata = $true }
    }
    return $addedMetadata -or ($Candidate.HasItemBuilds -and $Current.HasItemBuilds -and
        $Candidate.itemBuilds.Count -gt 0 -and $Current.itemBuilds.Count -eq 0) -or
        ($Candidate.HasSkillOrderData -and $Candidate.SkillOrderOptions.Count -gt $Current.SkillOrderOptions.Count)
}

function Get-KitSnapshot([string]$Key = 'catalog') {
    if ($script:kitSnapshots.ContainsKey($Key)) { return $script:kitSnapshots[$Key] }
    $data = $null
    $paths = @()
    if ($Key -eq 'catalog') { $paths += (Join-Path $PSScriptRoot 'aramkit-catalog.json') }
    if ($kitCacheFolder) { $paths += (Join-Path $kitCacheFolder "$Key.json") }
    foreach ($path in $paths) {
        if (!(Test-Path -LiteralPath $path -PathType Leaf)) { continue }
        try {
            $candidate = Read-KitSnapshot (Get-Content -LiteralPath $path -Raw -Encoding UTF8) $Key
            if (Test-NewerKitSnapshot $candidate $data) { $data = $candidate }
        } catch {
            Write-Verbose '저장된 ARAMKit 통계 파일을 읽지 못했어요.'
        }
    }
    $script:kitSnapshots[$Key] = $data
    return $data
}

function Get-KitAugmentRows($Snapshot) {
    if (!$Snapshot) { return }
    $z = 1.96
    $zSquared = $z * $z
    $rows = foreach ($record in $Snapshot.rows) {
        $games = [int]$record.sampleCount
        $winRate = [double]$record.winRate
        # Wilson lower confidence bound keeps extreme win rates from tiny samples below well-supported rows.
        $lowerBound = ($winRate + $zSquared / (2 * $games) -
            $z * [Math]::Sqrt(($winRate * (1 - $winRate) + $zSquared / (4 * $games)) / $games)) /
            (1 + $zSquared / $games)
        [pscustomobject]@{
            id=$record.id; winRate=$winRate; sampleCount=$games
            pickRate=$record.pickRate; LowerBound=$lowerBound
        }
    }
    $rows | Sort-Object @{Expression='LowerBound';Descending=$true}, @{Expression='sampleCount';Descending=$true}, id
}

function Get-RankedChampionAugments($Rows, $Catalog) {
    $counts = @{ prismatic=0; gold=0; silver=0 }
    foreach ($entry in $Rows) {
        $record = Get-KitValue $Catalog ([string]$entry.id)
        $kind = [string](Get-KitValue $record 'rarity')
        $name = Get-KitValue $record 'name'
        $rank = $null
        if ($counts.ContainsKey($kind)) {
            $counts[$kind]++
            $rank = $counts[$kind]
        }
        [pscustomobject]@{ Stats=$entry; Name=$name; Rarity=$kind; Rank=$rank }
    }
}

function New-ChampionAugmentIndex($Champion, $Augments) {
    $entries = @{}
    foreach ($entry in $Augments) {
        if (!$entry.Name) { continue }
        $key = Normalize-CardName $entry.Name
        if ($entries.ContainsKey($key)) { $entries[$key] = $null; continue }
        $entries[$key] = $entry
    }
    return @{ Name=$Champion.Name; Entries=$entries }
}
