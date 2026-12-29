function New-LauncherContext([string]$Root, [string]$Personal, [string]$ScriptPath) {
    $root = Get-SafePath $Root
    $personal = Get-SafePath $Personal
    $scriptPath = Get-SafePath $ScriptPath
    $code = [IO.Path]::GetDirectoryName($scriptPath)
    foreach ($protected in $personal,$code,([IO.Path]::Combine([Environment]::GetFolderPath('UserProfile'),'.codex'))) {
        if (Test-PathOverlap $root $protected) { throw 'Keep profile storage separate from Personal, Codex and the launcher directory.' }
    }
    return [pscustomobject]@{
        Root = $root; Personal = $personal; ScriptPath = $scriptPath
        ConfigPath = Get-SafePath "$root\launcher.json"
    }
}

function Enter-LauncherLock($Context, [int]$TimeoutMs = 35000) {
    $null = [IO.Directory]::CreateDirectory($Context.Root)
    $path = Get-SafePath "$($Context.Root)\launcher.lock"
    $timer = [Diagnostics.Stopwatch]::StartNew()
    do {
        try { return [IO.File]::Open($path,'OpenOrCreate','ReadWrite','None') }
        catch [IO.IOException] {
            # Two shortcuts can be clicked in quick succession.
            if ($timer.ElapsedMilliseconds -ge $TimeoutMs) {
                throw 'Another launcher operation is in progress or profile storage is not writable. Retry in a moment.'
            }
            Start-Sleep -Milliseconds 150
        }
    } while ($true)
}

function New-ProfileConfig($Context, [string]$ExePath) {
    return [pscustomobject]@{
        Schema = 1
        ExePath = $ExePath
        Profiles = @([pscustomobject]@{ Name = 'Personal'; UserData = $Context.Personal; Initial = 'started' })
    }
}

function Assert-ProfileConfig($Context, $Config) {
    if ($Config.Schema -is [string] -or $Config.Schema -ne 1 -or $Config.Profiles -isnot [array] -or
        $Config.ExePath -isnot [string] -or !$Config.Profiles.Count) { throw 'Unsupported launcher.json schema.' }
    $null = Get-SafePath $Config.ExePath
    $seen = [Collections.Generic.HashSet[string]]::new([StringComparer]::OrdinalIgnoreCase)
    foreach ($p in $Config.Profiles) {
        if ($p.Name -isnot [string] -or $p.UserData -isnot [string] -or $p.Initial -isnot [string] -or
            $p.Initial -cnotmatch '^(empty|started|[0-9A-F]{64})$') { throw 'Invalid profile registration.' }
        Assert-ProfileName $p.Name
        if (!$seen.Add($p.Name)) { throw 'Duplicate profile name.' }
        $expected = [IO.Path]::Combine($Context.Root,$p.Name)
        if ($p.Name -ieq 'Personal') {
            if ($p.Name -cne 'Personal' -or $p.Initial -cne 'started') { throw 'Personal is reserved.' }
            $expected = $Context.Personal
        }
        $actual = Get-SafePath $p.UserData
        if (!$actual.Equals($expected,[StringComparison]::OrdinalIgnoreCase)) {
            throw 'Unexpected userData path. Each additional profile must own its own directory under the launcher root.'
        }
        if ($p.Name -ne 'Personal' -and ![IO.Directory]::Exists($actual)) {
            throw 'Registered profile directory missing. Restore the directory or repair launcher.json.'
        }
    }
    if (!$seen.Contains('Personal')) { throw 'The original Personal registration is missing.' }
}

function Save-ProfileConfig($Context, $Config) {
    Assert-ProfileConfig $Context $Config
    $target = Get-SafePath $Context.ConfigPath
    $temp = Get-SafePath ($target + '.' + [guid]::NewGuid().ToString('N') + '.tmp')
    try {
        Write-NewJson $temp $Config
        if ([IO.File]::Exists($target)) {
            # PowerShell otherwise binds $null as the empty backup path.
            [IO.File]::Replace($temp,$target,[Management.Automation.Language.NullString]::Value)
        }
        else { [IO.File]::Move($temp,$target) }
    } finally { if ([IO.File]::Exists($temp)) { [IO.File]::Delete($temp) } }
}

function Get-RegisteredProfile($Config, [string]$Name) {
    Assert-ProfileName $Name
    foreach ($entry in $Config.Profiles) {
        if ($entry.Name.Equals($Name,[StringComparison]::OrdinalIgnoreCase)) { return $entry }
    }
    throw "Unknown profile '$Name'. Run list or create it first."
}

function Get-InitialFile([string]$UserData) {
    return Get-SafePath "$UserData\profiles\local-default\orca-data.json"
}

function Get-InitialDigest([string]$File) {
    # A Windows shortcut may inherit PSModulePath from a different host.
    # Use the framework implementation available to both PowerShell editions.
    $stream = [IO.File]::OpenRead($File)
    $hash = [Security.Cryptography.SHA256]::Create()
    try { return [BitConverter]::ToString($hash.ComputeHash($stream)).Replace('-','') }
    finally { $stream.Dispose(); $hash.Dispose() }
}

function Write-InitialState([string]$UserData, $State) {
    $file = Get-InitialFile $UserData
    $null = [IO.Directory]::CreateDirectory([IO.Path]::GetDirectoryName($file))
    Write-NewJson $file $State
    return Get-InitialDigest $file
}

function Assert-InitialDirectory($Profile) {
    if ($Profile.Initial -ceq 'started') { return }
    $dir = Get-SafePath $Profile.UserData
    if ($Profile.Initial -ceq 'empty') {
        if ([IO.Directory]::GetFileSystemEntries($dir).Length) { throw 'Expected an empty new profile. Refusing to adopt existing data.' }
        return
    }
    foreach ($child in 'profiles','local-default','orca-data.json') {
        $entries = [IO.Directory]::GetFileSystemEntries($dir)
        $dir = Get-SafePath "$dir\$child"
        if ($entries.Length -ne 1 -or $entries[0] -cne $dir) { throw 'Unexpected files in the new profile. Launch cancelled.' }
    }
    if ((Get-InitialDigest $dir) -cne $Profile.Initial) {
        throw 'Initial profile settings changed. Launch cancelled.'
    }
}

function New-RegisteredProfile($Context, $Config, [string]$Name, [string]$CopySettingsFrom, [bool]$IncludeProjects) {
    Assert-ProfileName $Name
    if ($Config.Profiles.Name -contains $Name -or $Name -in 'launcher.json','launcher.lock') {
        throw 'Profile name is reserved or already registered.'
    }
    $path = Get-SafePath "$($Context.Root)\$Name"
    $null = Get-InitialFile $path
    if (Test-Path -LiteralPath $path) { throw 'Profile destination already exists. Existing directories are never adopted or overwritten.' }
    if ($IncludeProjects -and !$CopySettingsFrom) { throw '-IncludeProjects requires -CopySettingsFrom.' }
    $profile = [pscustomobject]@{ Name = $Name; UserData = $path; Initial = 'empty' }
    $state = $null
    if ($CopySettingsFrom) {
        $source = Get-RegisteredProfile $Config $CopySettingsFrom
        $state = New-InitialState $Name
        $excluded = @($Context.Personal,$Context.Root,([IO.Path]::Combine([Environment]::GetFolderPath('UserProfile'),'.codex')))
        Import-ProfileState $state $source.UserData $IncludeProjects $excluded
    }
    # Publish in one directory rename. Never recurse through an existing tree.
    $staging = Get-SafePath ($Context.Root + '\.new-' + [guid]::NewGuid().ToString('N'))
    $null = [IO.Directory]::CreateDirectory($staging)
    try {
        if ($null -ne $state) { $profile.Initial = Write-InitialState $staging $state }
        [IO.Directory]::Move($staging,$path)
        Assert-InitialDirectory $profile
        $Config.Profiles += $profile
        Save-ProfileConfig $Context $Config
    } catch {
        # Preserve unexpected files and failed registrations for manual inspection.
        throw
    }
    $projectCount = 0
    if ($null -ne $state) { $projectCount = $state.repos.Count }
    [pscustomobject]@{ Created = $Name; UserData = $path; ImportedProjects = $projectCount }
}
