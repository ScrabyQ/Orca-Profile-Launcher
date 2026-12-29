# Strict projections, never a filtered clone. No shell text, arbitrary settings,
# agent credentials, execution/trust decisions, session state or source IDs.
function New-InitialState([string]$Name) {
    return [ordered]@{
        schemaVersion = 1
        settings = [ordered]@{
            machineName = "Orca $Name"
            codexShareHistoryAcrossAccounts = $false
            automaticAccountSwitching = $false
            experimentalAccountSwitching = $false
            nativeChatResumeWorkOnRestart = $false
            agentStatusHooksEnabled = $false
        }
        ui = [ordered]@{}
        repos = @()
        projectGroups = @()
        automations = @()
        automationRuns = @()
    }
}

function Copy-DisplaySettings($State, $Settings, $UI) {
    $choices = @{
        theme = 'system','light','dark'
        terminalCursorStyle = 'block','bar','underline'
        terminalLigatures = 'auto','always','never'
        markdownDefaultViewMode = 'rich','source','preview'
        uiLanguage = 'system','en','ru','fr','de','es','ja','ko','zh-CN','zh-TW','pt-BR','it','pl','uk'
        sourceControlViewMode = 'list','tree'
        agentDefaultSurface = 'terminal','chat'
    }
    foreach ($key in $choices.Keys) {
        $value = Get-Field $Settings $key
        if ($value -is [string] -and $value -cin $choices[$key]) { $State.settings[$key] = $value }
    }
    foreach ($key in @('editorMinimapEnabled','editorInlineBlame','editorHighlightAmbiguousCharacters',
        'editorWordWrap','richMarkdownSpellcheckEnabled','terminalCursorBlink','terminalUseSeparateLightTheme',
        'terminalAnimateSplits','terminalEqualizeSplits','terminalMouseHideWhileTyping','terminalFocusFollowsMouse',
        'terminalScrollOnUserInput','reduceVisualEffects','rightSidebarOpenByDefault','showGitIgnoredFiles')) {
        $value = Get-Field $Settings $key
        if ($value -is [bool]) { $State.settings[$key] = $value }
    }
    foreach ($key in 'terminalDividerColorDark','terminalDividerColorLight','leftSidebarTintColor') {
        $value = Get-Field $Settings $key
        if ($value -is [string] -and $value -match '^#[a-f0-9]{6}$') { $State.settings[$key] = $value }
    }
    $ranges = @{
        terminalFontSize = 6,60; terminalFontWeight = 100,900; terminalFontWeightBold = 100,900
        terminalLineHeight = 1,3; terminalInactivePaneOpacity = 0,1; terminalActivePaneOpacity = 0,1
        terminalScrollSensitivity = 0.1,10; terminalDividerThicknessPx = 1,10
    }
    foreach ($key in $ranges.Keys) {
        $value = Get-Field $Settings $key
        if (($value -is [long] -or $value -is [int] -or $value -is [double]) -and
            $value -ge $ranges[$key][0] -and $value -le $ranges[$key][1]) { $State.settings[$key] = $value }
    }
    foreach ($key in 'sidebarWidth','rightSidebarWidth') {
        $value = Get-Field $UI $key
        if (($value -is [long] -or $value -is [int] -or $value -is [double]) -and
            $value -ge 100 -and $value -le 1600) { $State.ui[$key] = $value }
    }
    foreach ($key in 'rightSidebarOpen','hideDefaultBranchWorkspace','showActiveOnly') {
        $value = Get-Field $UI $key
        if ($value -is [bool]) { $State.ui[$key] = $value }
    }
    $state.ui['_sortBySmartMigrated'] = $true
    $layout = @{groupBy='repo','none','status'; sortBy='recent','manual','smart','name'
        activityBarPosition='top','left','bottom'; projectOrderBy='manual','name','recent'}
    foreach ($key in $layout.Keys) {
        $value = Get-Field $UI $key
        if ($value -is [string] -and $value -cin $layout[$key]) { $State.ui[$key] = $value }
    }
}

function Test-LocalRegistration($Entry) {
    $owner = Get-Field $Entry 'executionHostId'
    return !(Get-Field $Entry 'connectionId') -and (!$owner -or $owner -ceq 'local') -and
           !(Get-Field $Entry 'orcadRetained')
}

function Copy-LocalRegistrations($State, $Repos, $Groups, $UI, [string[]]$ExcludedRoots) {
    $time = [DateTimeOffset]::UtcNow.ToUnixTimeMilliseconds()
    $repoMap = @{}
    $groupMap = @{}
    $parents = @{}
    $seen = @{}
    foreach ($group in $Groups) {
        if (!(Test-LocalRegistration $group) -or $group.id -notmatch '^[a-f0-9-]{36}$' -or
            $group.name -isnot [string] -or $group.name -notmatch '^[\p{L}\p{M}\p{Nd} _.-]{1,64}$') { continue }
        if ($groupMap.ContainsKey($group.id)) { throw 'Duplicate project group.' }
        $groupMap[$group.id] = [guid]::NewGuid().ToString()
        $parents[$group.id] = Get-Field $group 'parentGroupId'
    }
    foreach ($repo in $Repos) {
        if (!(Test-LocalRegistration $repo) -or $repo.path -isnot [string] -or
            $repo.id -notmatch '^[a-f0-9-]{36}$' -or (Get-Field $repo 'kind') -notin @($null,'git','folder')) { continue }
        try { $path = Get-SafePath $repo.path } catch { continue }
        if (![IO.Directory]::Exists($path) -or $seen.ContainsKey($path)) { continue }
        if (@($ExcludedRoots | Where-Object { Test-PathOverlap $path $_ }).Count) { continue }
        $seen[$path] = $true
        $id = [guid]::NewGuid().ToString()
        $repoMap[$repo.id] = $id
        $entry = [ordered]@{
            id = $id; path = $repo.path; displayName = [IO.Path]::GetFileName($path)
            badgeColor = '#64748b'; addedAt = $time; kind = 'git'
        }
        if ((Get-Field $repo 'kind') -ceq 'folder') { $entry.kind = 'folder' }
        $label = Get-Field $repo 'displayName'
        if ($label -is [string] -and $label -match '^[\p{L}\p{M}\p{Nd} _.-]{1,64}$') { $entry.displayName = $label }
        $color = Get-Field $repo 'badgeColor'
        if ($color -is [string] -and $color -match '^#[a-f0-9]{6}$') { $entry.badgeColor = $color }
        $groupId = Get-Field $repo 'projectGroupId'
        if ($groupId -and $groupMap.ContainsKey($groupId)) {
            $entry.projectGroupId = $groupMap[$groupId]
            $order = Get-Field $repo 'projectGroupOrder'
            if (($order -is [long] -or $order -is [int]) -and $order -ge 0 -and $order -lt 100000) {
                $entry.projectGroupOrder = $order
            }
        }
        $State.repos += $entry
    }
    foreach ($group in $Groups) {
        if (!$groupMap.ContainsKey($group.id)) { continue }
        $groupId = $groupMap[$group.id]
        $parent = $parents[$group.id]
        $parentId = $null
        if ($parent -and $groupMap.ContainsKey($parent)) {
            $parentId = $groupMap[$parent]
            $visited = @{}
            while ($parent -and $parents.ContainsKey($parent)) {
                if ($visited.ContainsKey($parent)) { throw 'Project group cycle.' }
                $visited[$parent] = $true
                $parent = $parents[$parent]
            }
        }
        # A manual group preserves the label without watching the original parent folder.
        $State.projectGroups += [ordered]@{
            id = $groupId; name = $group.name; parentPath = $null; parentGroupId = $parentId
            createdFrom = 'manual'; tabOrder = $State.projectGroups.Count
            isCollapsed = ((Get-Field $group 'isCollapsed') -is [bool] -and $group.isCollapsed)
            color = $null; createdAt = $time; updatedAt = $time
        }
    }
    $State.ui.manualRepoOrder = @(foreach ($old in (Get-Field $UI 'manualRepoOrder')) {
        if ($old -is [string] -and $repoMap.ContainsKey($old)) { $repoMap[$old] }
    })
    $skipped = @($Repos).Count - $State.repos.Count
    if ($skipped -gt 0) { Write-Warning "$skipped unavailable, remote, duplicate or unsafe project registrations skipped." }
}

function Open-OfflineProfile([string]$UserData) {
    $index = Get-SafePath "$UserData\orca-profile-index.json"
    if (![IO.File]::Exists($index)) { throw 'No initialized Orca profile index at source.' }
    $locks = @()
    try {
        $locks += [IO.File]::Open($index,'Open','Read','Read')
        $data = Read-PrivateJson $index
        $active = $data.activeProfileId
        if ($data.schemaVersion -ne 1 -or $active -isnot [string] -or $active -notmatch '^[a-zA-Z0-9_-]{1,80}$' -or
            @($data.profiles | Where-Object { $_.id -ceq $active }).Count -ne 1) { throw 'Invalid source profile index.' }
        $db = Get-SafePath "$UserData\profiles\$active\profile-state.db"
        $locks += [IO.File]::Open($db,'Open','Read','Read')
        foreach ($file in "$UserData\orca-runtime.json","$db-wal","$db-shm","$db-journal") {
            if (Test-Path -LiteralPath $file) { throw 'Profile may be active.' }
        }
        return [pscustomobject]@{ Database = $db; Active = $active; Locks = $locks }
    } catch {
        foreach ($fileLock in $locks) { $fileLock.Dispose() }
        throw 'Source is not a supported offline profile. Quit Orca normally and wait for its database to close. Never delete WAL, lock or runtime files to force an import.'
    }
}

function Import-ProfileState($State, [string]$UserData, [bool]$IncludeProjects, [string[]]$ExcludedRoots) {
    if (!('OrcaProfiles.ReadOnlySqlite' -as [type])) {
        Add-Type -Path (Join-Path $PSScriptRoot 'ReadOnlySqlite.cs') -ErrorAction Stop
    }
    $source = Open-OfflineProfile $UserData
    try {
        $domains = @('settings','ui')
        if ($IncludeProjects) { $domains += 'repos','projectGroups' }
        $documents = @{}
        foreach ($domain in $domains) {
            $raw = [OrcaProfiles.ReadOnlySqlite]::ReadDocument($source.Database,$source.Active,$domain)
            try {
                if ($domain -in 'repos','projectGroups') {
                    if ($raw.TrimStart()[0] -ne '[') { throw 'Expected an array' }
                    $documents[$domain] = @($raw | ConvertFrom-Json -ErrorAction Stop | ForEach-Object { $_ })
                } else {
                    if ($raw.TrimStart()[0] -ne '{') { throw 'Expected an object' }
                    $documents[$domain] = $raw | ConvertFrom-Json -ErrorAction Stop
                }
            } catch { throw 'Unsupported Orca document. No data was imported.' }
        }
        Copy-DisplaySettings $State $documents.settings $documents.ui
        if ($IncludeProjects) {
            Copy-LocalRegistrations $State $documents.repos $documents.projectGroups $documents.ui $ExcludedRoots
        }
    } finally { foreach ($fileLock in $source.Locks) { $fileLock.Dispose() } }
}
