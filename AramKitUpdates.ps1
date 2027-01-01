$script:kitRefresh = @{
    Timer=$null; Client=$null; Cancellation=$null; Task=$null; Requested=$null; NextCheck=[DateTime]::MinValue
}

function Save-KitSnapshot([string]$Json, [string]$Key) {
    $updated = Read-KitSnapshot $Json $Key
    if (!(Test-NewerKitSnapshot $updated (Get-KitSnapshot $Key))) { return $false }
    $script:kitSnapshots[$Key] = $updated
    if ($kitCacheFolder) {
        $path = Join-Path $kitCacheFolder "$Key.json"
        $temp = $path + '.' + [guid]::NewGuid().ToString('N') + '.tmp'
        try {
            [void][IO.Directory]::CreateDirectory($kitCacheFolder)
            [IO.File]::WriteAllText($temp,$Json,[Text.UTF8Encoding]::new($false))
            if ([IO.File]::Exists($path)) { [IO.File]::Replace($temp,$path,[NullString]::Value) }
            else { [IO.File]::Move($temp,$path) }
        } catch {
            Write-Verbose 'ARAMKit 통계를 디스크에 저장하지 못했어요.'
        } finally {
            if ([IO.File]::Exists($temp)) { [IO.File]::Delete($temp) }
        }
    }
    return $true
}

function Update-AramKitStatistics {
    $state = $script:kitRefresh
    $now = [DateTime]::UtcNow
    $selection = $script:activeChampion
    $id = if ($selection) { [string]$selection.Id } else { '' }
    try {
        if ($state.Task) {
            if (!$state.Task.IsCompleted) { return }
            $finished = $state.Task
            $state.Task = $null
            $result = $finished.GetAwaiter().GetResult()
            $state.NextCheck = $now.AddHours(6)
            $catalogChanged = $result.CatalogJson -and (Save-KitSnapshot $result.CatalogJson 'catalog')
            $championChanged = $result.ChampionJson -and (Save-KitSnapshot $result.ChampionJson $state.Requested)
            if ($id -and $id -eq $state.Requested) {
                $champion = Get-KitSnapshot $id
                if (!$champion -or !$champion.HasItemBuildRateData -or !$champion.HasSkillOrderData) {
                    $state.NextCheck = $now.AddMinutes(2)
                }
            }

            if ($catalogChanged) {
                $script:kitAugmentNames = New-KitAugmentNameIndex (Get-KitSnapshot).names $script:catalog.Entries
            }
            if ($selection -and ($catalogChanged -or ($championChanged -and $id -eq $state.Requested))) {
                Set-ChampionAugmentStats $selection $selection.StatisticsCatalog $selection.Source
            } elseif ($catalogChanged) {
                Update-KitSourceLabel
            }
            if (($catalogChanged -or ($championChanged -and $id -eq $state.Requested)) -and $indicator.Visible) {
                Show-Offer $watch.Names $watch.Area $watch.Layout
            }
            return
        }

        if ($id -eq $state.Requested -and ($now -lt $state.NextCheck -or
            ([AugmentWindow]::GameWindowExists() -and $selection -and $selection.Snapshot -and
                $selection.Snapshot.HasItemBuildRateData -and $selection.Snapshot.HasSkillOrderData))) { return }
        $catalog = Get-KitSnapshot
        $champion = if ($id) { Get-KitSnapshot $id }
        $catalogRevision = if ((Get-KitValue $catalog 'allMatches') -and $catalog.ChampionRanksById.Count -and
            $catalog.HasAugmentIconMetadata) {
            $catalog.revision
        } else { '' }
        $championRevision = if ($champion -and $champion.HasSkillOrderData -and
            $champion.HasItemBuildRateData -and $champion.itemBuilds.Count) { $champion.revision } else { '' }
        $state.Requested = $id
        $state.Task = $state.Client.CheckAsync($id,$catalogRevision,$championRevision,$state.Cancellation.Token)
    } catch {
        $state.NextCheck = $now.AddMinutes(2)
        if ($selection -and !$selection.Entries.Count -and $id -eq $state.Requested) {
            $status.Text = "$($selection.Name) · ARAMKit 통계 연결 대기 중"
        }
        Write-Verbose 'ARAMKit 통계를 갱신하지 못했어요.'
    }
}

function Start-AramKitUpdates {
    $state = $script:kitRefresh
    try {
        Add-Type -Path (Join-Path $PSScriptRoot 'AramKitUpdater.cs') -ReferencedAssemblies System.dll,System.Core.dll,System.Net.Http.dll,System.Web.Extensions.dll
        $state.Client = [AramKitUpdater]::new()
        $state.Cancellation = [Threading.CancellationTokenSource]::new()
        $state.Timer = [Windows.Forms.Timer]::new()
        $state.Timer.Interval = 750
        $state.Timer.Add_Tick({ Update-AramKitStatistics })
        $state.Timer.Start()
    } catch {
        Stop-AramKitUpdates
        Write-Verbose 'ARAMKit 통계 갱신을 시작하지 못했어요.'
    }
}

function Stop-AramKitUpdates {
    $state = $script:kitRefresh
    if ($state.Timer) { $state.Timer.Stop(); $state.Timer.Dispose() }
    if ($state.Cancellation) { $state.Cancellation.Cancel() }
    if ($state.Client) { $state.Client.Dispose() }
    if ($state.Cancellation) { $state.Cancellation.Dispose() }
}
