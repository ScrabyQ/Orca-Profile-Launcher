#requires -Version 5.1
# Standalone offline tests. No installed Orca, phone, network or real userData.
Set-StrictMode -Version Latest
$ErrorActionPreference = 'Stop'
$repository = Split-Path $PSScriptRoot -Parent
foreach ($component in 'Paths','Profiles','Import','Runtime') { . "$repository\lib\$component.ps1" }
if (!('SyntheticOrcaDb' -as [type])) { Add-Type -Path "$PSScriptRoot\Fixture.cs" }
$script:passed = 0

function Check([bool]$Condition, [string]$Label) {
    if (!$Condition) { throw "FAIL: $Label" }
    $script:passed++
}

function ExpectFailure([scriptblock]$Action, [string]$TestName, [string]$Pattern = '.') {
    $caught = $null
    try { $null = & $Action } catch { $caught = $_.Exception.Message }
    Check ($caught -and $caught -match $Pattern) $TestName
}

function New-TestDirectory([string]$Path) {
    return [IO.Directory]::CreateDirectory($Path).FullName
}

function New-TestDatabase([string]$Root, [string]$Fault = '') {
    $dir = New-TestDirectory "$Root\profiles\local-default"
    Write-NewJson "$Root\orca-profile-index.json" @{
        schemaVersion=1; activeProfileId='local-default'; profiles=@(@{id='local-default'})
    }
    $db = "$dir\profile-state.db"
    [SyntheticOrcaDb]::Create($db,$fixture,$Fault)
    return $db
}

function Write-TestArchive([string]$Path) {
    $content = [Text.Encoding]::UTF8.GetBytes('{"name":"orca","version":"1.4.326"}')
    $header = [Text.Encoding]::UTF8.GetBytes(('{"files":{"package.json":{"size":' + $content.Length + ',"offset":"0"}}}'))
    $w = [IO.BinaryWriter]::new([IO.File]::Open($Path,'CreateNew'))
    try {
        $w.Write([int]4); $w.Write([int]($header.Length+8))
        $w.Write([int]($header.Length+4)); $w.Write([int]$header.Length)
        $w.Write($header); $w.Write($content)
    } finally { $w.Dispose() }
}

# Build non-ASCII strings without depending on the Windows PowerShell code page.
$label = 'Team ' + [char]0x0416 + [char]0x754c
$temp = [IO.Path]::GetFullPath([IO.Path]::GetTempPath()).TrimEnd('\')
$leaf = 'op-' + [guid]::NewGuid().ToString('N').Substring(0,10)
$base = New-TestDirectory "$temp\$leaf"
try {
    foreach ($n in 'Work','Test-1','QA.dev','Lab_2',$label) { Assert-ProfileName $n; Check $true "valid name $n" }
    foreach ($n in '','..','.. \','test.',' test','work ','COM1','con.ini','NUL','A:B','a/b','a\b',
        'Test"','a&b','a*b','a?b','LPT9','prn.abc','abc..def',('X' * 49),('a' + [char]0x202e)) {
        ExpectFailure { Assert-ProfileName $n } "invalid profile name $n"
    }
    foreach ($path in '.','relative','C:here','\\server\share','\\?\C:\root','C:\','C:\x\..\x',
        'C:\x\.\y','C:\x:y','C:\x*','C:\aux.txt','C:\x \y','C:\file"','C:\X\\Y','C:\x|y') {
        ExpectFailure { Get-SafePath $path } "invalid path $path"
    }
    Check ((Get-SafePath "$base/Example Folder/$label") -ceq "$base\Example Folder\$label") 'absolute path normalization'
    Check (Test-PathOverlap "$base\x" "$base\X\sub") 'overlap case independent'
    Check (!(Test-PathOverlap "$base\x" "$base\xy")) 'sibling prefix'
    $project = New-TestDirectory "$base\Project's $label"
    $exe = "$base\Orca.exe"
    $manifest = "$base\archive"
    Write-TestArchive $manifest
    Check ((Get-OrcaPackageVersion $manifest) -eq '1.4.326') 'ASAR version'
    ExpectFailure { Get-OrcaPackageVersion $PSCommandPath } 'refuse arbitrary manifest'
    ExpectFailure { Get-OrcaInstall $PSCommandPath } 'reject non-Orca executable'
    $original = "$base\original"
    $ctx = New-LauncherContext "$base\data" $original "$base\src\Start-Orca.ps1"
    ExpectFailure { New-LauncherContext "$original\other" $original $ctx.ScriptPath } 'no nesting in Personal'
    ExpectFailure { New-LauncherContext "$base\src\data" $original $ctx.ScriptPath } 'no storage in source'
    $lock = Enter-LauncherLock $ctx
    try { ExpectFailure { Enter-LauncherLock $ctx 0 } 'concurrent writers refused' 'progress' }
    finally { $lock.Dispose() }
    $cfg = New-ProfileConfig $ctx $exe
    $first = New-RegisteredProfile $ctx $cfg $label '' $false
    Check ([IO.Directory]::GetFileSystemEntries($first.UserData).Length -eq 0) 'empty by default'
    Check (![IO.Directory]::Exists($original)) 'Personal untouched'
    $cfg = Read-PrivateJson $ctx.ConfigPath
    Assert-ProfileConfig $ctx $cfg
    Check ($cfg.Profiles[1].Name -ceq $label) 'UTF-8 round trip'
    Check ((Get-RegisteredProfile $cfg 'personal').UserData -eq $original) 'original implicit registration'
    ExpectFailure { New-RegisteredProfile $ctx $cfg ($label.ToUpperInvariant()) '' $false } 'case-insensitive duplicate'
    ExpectFailure { New-RegisteredProfile $ctx $cfg 'Personal' '' $false } 'Personal reserved'
    ExpectFailure { New-RegisteredProfile $ctx $cfg 'Work' '' $true } 'explicit copy source required'
    ExpectFailure { New-RegisteredProfile $ctx $cfg 'launcher.json' '' $false } 'config name reserved'
    ExpectFailure { Get-RegisteredProfile $cfg 'Unknown' } 'unknown name'
    $null = New-TestDirectory "$base\data\Taken"
    ExpectFailure { New-RegisteredProfile $ctx $cfg 'Taken' '' $false } 'cannot adopt existing directory'
    $bad = Read-PrivateJson $ctx.ConfigPath
    $bad.Profiles[1].UserData = $original
    ExpectFailure { Assert-ProfileConfig $ctx $bad } 'duplicate paths'
    $bad.Profiles[1].UserData = "$base\outside"
    ExpectFailure { Assert-ProfileConfig $ctx $bad } 'path outside root'
    $bad = Read-PrivateJson $ctx.ConfigPath
    $bad.Schema = 2
    ExpectFailure { Assert-ProfileConfig $ctx $bad } 'unknown schema'
    [IO.File]::WriteAllText("$base\invalid",'{not json')
    ExpectFailure { Read-PrivateJson "$base\invalid" } 'corrupt JSON'
    [IO.File]::WriteAllText("$($first.UserData)\unexpected",'fixture')
    ExpectFailure { Assert-InitialDirectory $cfg.Profiles[1] } 'foreign files before first launch'
    [IO.File]::Delete("$($first.UserData)\unexpected")
    $junction = "$base\redirect"
    $null = New-Item -ItemType Junction -Path $junction -Target $project
    try {
        ExpectFailure { Get-SafePath "$junction\file" } 'junction ancestor refused'
        ExpectFailure { Get-SafePath $junction } 'junction refused'
    } finally { [IO.Directory]::Delete($junction) }

    $group = [guid]::NewGuid().ToString()
    $repo = [guid]::NewGuid().ToString()
    $fixture = [string[]]@(
        '{"theme":"dark","terminalFontSize":18,"terminalCursorBlink":false,"editorWordWrap":"unsafe","uiLanguage":"unsafe","httpProxyUrl":"unsafe","codexShareHistoryAcrossAccounts":true,"automaticAccountSwitching":true,"nativeChatResumeWorkOnRestart":true,"codexManagedAccounts":[{"id":"unsafe"}]}'
        '{"sidebarWidth":334,"manualRepoOrder":[],"lastActiveRepoId":"unsafe"}'
        (ConvertTo-Json -Depth 6 -InputObject @(
            @{id=$repo; path=$project; kind='git'; displayName='Example'; projectGroupId=$group
              hookSettings=@{setup='unsafe'}; agentWorkspaceTrust='unsafe'; gitUsername='unsafe'}
            @{id=[guid]::NewGuid().ToString(); path=$project; connectionId='unsafe'}
            @{id=[guid]::NewGuid().ToString(); path="$base\missing"; kind='folder'}
        ))
        (ConvertTo-Json -Depth 5 -InputObject @(@{id=$group; name='QA'; parentPath='unsafe'; hookSettings=@{setup='unsafe'}}))
    )
    $dbPath = New-TestDatabase $original
    $digest = Get-InitialDigest $dbPath
    $writer = [IO.File]::Open($dbPath,'Open','ReadWrite','ReadWrite')
    try { ExpectFailure { Open-OfflineProfile $original } 'active DB writer' 'offline' } finally { $writer.Dispose() }
    foreach ($busy in "$dbPath-wal","$dbPath-shm","$dbPath-journal","$original\orca-runtime.json") {
        [IO.File]::WriteAllText($busy,'busy')
        try { ExpectFailure { Open-OfflineProfile $original } 'active sidecar' 'offline' } finally { [IO.File]::Delete($busy) }
    }
    foreach ($fault in 'hash','version','parts','id') {
        $dir = "$base\$fault"
        $null = New-TestDatabase $dir $fault
        ExpectFailure { Import-ProfileState (New-InitialState 'Test') $dir $false @() } "refuse $fault"
    }
    $settings = New-RegisteredProfile $ctx $cfg 'Looks' 'Personal' $false
    $seed = Read-PrivateJson (Get-InitialFile $settings.UserData)
    Check ($seed.repos.Count -eq 0 -and $seed.projectGroups.Count -eq 0) 'settings alone exclude projects'
    Check ($seed.settings.theme -eq 'dark' -and $seed.settings.terminalFontSize -eq 18) 'enum and number imported'
    Check ($seed.settings.terminalCursorBlink -eq $false) 'false value preserved'
    Check (!$seed.settings.codexShareHistoryAcrossAccounts -and !$seed.settings.automaticAccountSwitching) 'safety settings forced'
    Check (!$seed.settings.nativeChatResumeWorkOnRestart -and !$seed.settings.agentStatusHooksEnabled) 'no restart or hooks'
    $work = New-RegisteredProfile $ctx $cfg 'Work' 'Personal' $true
    $seedFile = Get-InitialFile $work.UserData
    $seed = Read-PrivateJson $seedFile
    Check ($seed.repos.Count -eq 1 -and $seed.repos[0].path -ceq $project) 'explicit local registrations'
    Check ($seed.repos[0].id -ne $repo -and $seed.repos[0].projectGroupId -eq $seed.projectGroups[0].id) 'fresh linked IDs'
    Check ($seed.projectGroups[0].id -ne $group -and !$seed.projectGroups[0].parentPath) 'manual group'
    Check (![IO.File]::ReadAllText($seedFile).Contains('unsafe')) 'untrusted fields rejected'
    Check ($seed.automations.Length -eq 0 -and $seed.automationRuns.Length -eq 0) 'no automation state'
    Check ((Get-InitialDigest $dbPath) -eq $digest -and ![IO.File]::Exists("$dbPath-wal")) 'source unchanged'
    $cfg = Read-PrivateJson $ctx.ConfigPath
    $wp = Get-RegisteredProfile $cfg 'work'
    Assert-InitialDirectory $wp
    [IO.File]::AppendAllText($seedFile,' ')
    ExpectFailure { Assert-InitialDirectory $wp } 'changed seed blocked'
    $before = $env:ORCA_USER_DATA_PATH
    $info = New-OrcaStartInfo $exe $cfg.Profiles[1]
    Check ($info.Arguments -ceq ('--user-data-dir="' + $first.UserData + '"')) 'quoted argument'
    Check ($info.EnvironmentVariables['ORCA_USER_DATA_PATH'] -ceq $first.UserData) 'profile routing'
    Check (!$info.UseShellExecute -and !$info.EnvironmentVariables.ContainsKey('CODEX_HOME')) 'no shell or blind override'
    Check ($env:ORCA_USER_DATA_PATH -ceq $before) 'caller environment unchanged'
    $envMap = @{ ORCA_USER_DATA_PATH='other'; ORCA_CODEX_HOME='managed'; CODEX_HOME='managed'
        ORCA_E2E_USER_DATA_DIR='other'; ORCA_TERMINAL_HANDLE='fixture'; APPDATA='local' }
    Set-OrcaChildEnvironment $envMap 'Personal' $original
    Check ($envMap.Count -eq 2 -and $envMap.ORCA_USER_DATA_PATH -eq $original -and $envMap.APPDATA -eq 'local') 'remove nested Orca routing'
    $envMap = @{CODEX_HOME='custom'; OPENAI_API_KEY='fixture'; CODEX_API_KEY='fixture'}
    Set-OrcaChildEnvironment $envMap 'Personal' $original
    Check ($envMap.CODEX_HOME -eq 'custom') 'preserve deliberate Personal home'
    Set-OrcaChildEnvironment $envMap 'Work' $wp.UserData
    Check ($envMap.Count -eq 1 -and $envMap.ORCA_USER_DATA_PATH -eq $wp.UserData) 'strip inherited provider overrides for Work'
    $a = $cfg.Profiles[0].UserData
    $b = $cfg.Profiles[1].UserData
    $idA = [guid]::NewGuid().ToString()
    Write-NewJson "$a\host-installation.json" @{installationId=$idA}
    Write-NewJson "$b\host-installation.json" @{installationId=$idA}
    ExpectFailure { Get-ProfileStatus $cfg } 'duplicate installation ID' 'Duplicate Host'
    [IO.File]::Delete("$b\host-installation.json")
    Write-NewJson "$b\host-installation.json" @{installationId=[guid]::NewGuid().ToString()}
    $testPublic = [Convert]::ToBase64String([byte[]]::new(32))
    foreach ($folder in $a,$b) { Write-NewJson "$folder\orca-e2ee-keypair.json" @{publicKeyB64=$testPublic} }
    ExpectFailure { Get-ProfileStatus $cfg } 'duplicate public identity' 'Duplicate Pairing'
    [IO.File]::Delete("$b\orca-e2ee-keypair.json")
    $bytes = [byte[]]::new(32); $bytes[0] = 1
    Write-NewJson "$b\orca-e2ee-keypair.json" @{publicKeyB64=[Convert]::ToBase64String($bytes)}
    $rows = @(Get-ProfileStatus $cfg)
    Check ($rows[0].Identity -eq 'Distinct' -and $rows[2].Identity -eq 'Pending') 'present vs pending identities'
    Check (!(ConvertTo-Json $rows).Contains($testPublic)) 'redacted status'
    $cfg.ExePath = [Diagnostics.Process]::GetCurrentProcess().MainModule.FileName
    $rtId = [guid]::NewGuid().ToString()
    $pipe = '\\.\pipe\orca-' + $PID + '-' + $rtId.Substring(0,4)
    $metadata = @{runtimeId=$rtId; pid=$PID; transports=@(
        @{kind='named-pipe';endpoint=$pipe}; @{kind='websocket';endpoint='ws://127.0.0.1:6770'}
    )}
    Write-NewJson "$a\orca-runtime.json" $metadata
    $live = @(Get-ProfileStatus $cfg)
    Check ($live[0].Running -and $live[0].Port -eq 6770 -and $live[0].PID -eq $PID) 'live runtime metadata'
    Check (!(ConvertTo-Json $live).Contains($rtId)) 'runtime id redacted'
    Write-NewJson "$b\orca-runtime.json" $metadata
    ExpectFailure { Get-ProfileStatus $cfg } 'duplicate live runtime' 'Duplicate'
    [IO.File]::Delete("$b\orca-runtime.json")
    $metadata.transports[0].endpoint = '\\.\pipe\unrelated'
    Write-NewJson "$b\orca-runtime.json" $metadata
    ExpectFailure { Get-ProfileStatus $cfg } 'wrong named pipe' 'Invalid local pipe'
    [IO.File]::Delete("$b\orca-runtime.json")
    $cfg.ExePath = $exe
    Check (!(@(Get-ProfileStatus $cfg)[0].Running)) 'PID reused by other program'
    $links = New-TestDirectory "$base\links"
    $shortcut = New-OrcaShortcut $ctx $cfg $cfg.Profiles[1] $links
    $link = [OrcaProfiles.Shortcut]::Read($shortcut)
    Check ($link[1].Contains($label) -and $link[1] -notmatch 'ExecutionPolicy|Bypass') 'Unicode shortcut and execution policy'
    Check ((New-OrcaShortcut $ctx $cfg $cfg.Profiles[1] $links) -ceq $shortcut) 'idempotent shortcut'
    [IO.File]::Delete($shortcut)
    [OrcaProfiles.Shortcut]::Create($shortcut,$link[0],'different',$base,$exe,'Synthetic link')
    ExpectFailure { New-OrcaShortcut $ctx $cfg $cfg.Profiles[1] $links } 'unrelated shortcut protected'
    "PASS - $script:passed checks on PowerShell $($PSVersionTable.PSVersion)"
} finally {
    # Only the randomly named synthetic tree. Refuse cleanup through reparse points.
    if ([IO.Path]::GetDirectoryName($base) -ne $temp -or [IO.Path]::GetFileName($base) -ne $leaf -or
        $leaf -notmatch '^op-[0-9a-f]{10}$' -or ([IO.File]::GetAttributes($base) -band 1024) -or
        @(Get-ChildItem -LiteralPath $base -Recurse -Force -Attributes ReparsePoint).Count) { throw 'Unsafe test cleanup path.' }
    Remove-Item -LiteralPath $base -Force -Recurse
}
