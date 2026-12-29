#requires -Version 5.1
<#
.SYNOPSIS
Create, inspect and launch independent Orca Desktop userData directories on Windows.
.EXAMPLE
.\Start-Orca.ps1 create -Profile 'Team A'
.EXAMPLE
.\Start-Orca.ps1 create -Profile Work -CopySettingsFrom Personal -IncludeProjects
.EXAMPLE
.\Start-Orca.ps1 -Profile Work
.EXAMPLE
.\Start-Orca.ps1 shortcut -Profile Personal
#>
[CmdletBinding()]
param(
    [Parameter(Position=0)]
    [ValidateSet('create','list','launch','shortcut')]
    [string]$Command,
    [Parameter(Position=1)]
    [ValidateNotNullOrEmpty()][string]$Profile,
    [ValidateNotNullOrEmpty()][string]$ExePath,
    [ValidateNotNullOrEmpty()][string]$ProfilesRoot,
    [ValidateNotNullOrEmpty()][string]$CopySettingsFrom,
    [switch]$IncludeProjects,
    [ValidateNotNullOrEmpty()][string]$ShortcutDirectory,
    [switch]$AllowUntestedVersion
)
Set-StrictMode -Version Latest
$ErrorActionPreference = 'Stop'
if ([Environment]::OSVersion.Platform -ne [PlatformID]::Win32NT) { throw 'Windows is required.' }
. "$PSScriptRoot\lib\Paths.ps1"
. "$PSScriptRoot\lib\Profiles.ps1"
. "$PSScriptRoot\lib\Import.ps1"
. "$PSScriptRoot\lib\Runtime.ps1"

if (!$Command) { if ($Profile) { $Command = 'launch' } else { $Command = 'list' } }
if ($Command -eq 'list') {
    if ($Profile) { throw 'list shows all profiles. Omit -Profile.' }
} else { Assert-ProfileName $Profile }
if (($CopySettingsFrom -or $IncludeProjects) -and $Command -ne 'create') { throw 'Copy options are only available during create.' }
if ($ShortcutDirectory -and $Command -ne 'shortcut') { throw '-ShortcutDirectory requires shortcut.' }
if (!$ProfilesRoot) { $ProfilesRoot = [IO.Path]::Combine([Environment]::GetFolderPath('LocalApplicationData'),'OrcaProfiles') }
$personalPath = [IO.Path]::Combine([Environment]::GetFolderPath('ApplicationData'),'orca')
$context = New-LauncherContext $ProfilesRoot $personalPath $PSCommandPath
$lock = Enter-LauncherLock $context
try {
    $config = $null
    if ([IO.File]::Exists($context.ConfigPath)) {
        $config = Read-PrivateJson $context.ConfigPath
        Assert-ProfileConfig $context $config
        if (!$ExePath) { $ExePath = $config.ExePath }
    }
    $install = Find-OrcaInstall $ExePath
    $save = $false
    if (!$config) { $config = New-ProfileConfig $context $install.ExePath; $save = $true }
    elseif ($install.ExePath -ine $config.ExePath) { $config.ExePath = $install.ExePath; $save = $true }
    Assert-ProfileConfig $context $config
    $tested = $install.Version -ceq '1.4.326'
    if (!$tested) {
        Write-Warning "Orca $($install.Version) is untested. Review its profile and account behavior."
        if ($CopySettingsFrom) { throw 'Settings import requires Orca 1.4.326.' }
        if ($Command -eq 'launch' -and !$AllowUntestedVersion) { throw 'Review compatibility first. -AllowUntestedVersion is required for launch.' }
    }
    Write-Verbose "Orca $($install.Version) at $($install.ExePath)"
    $rows = @(Get-ProfileStatus $config)
    if ($Command -eq 'create') {
        New-RegisteredProfile $context $config $Profile $CopySettingsFrom $IncludeProjects.IsPresent
    } elseif ($Command -eq 'list') {
        $rows
    } else {
        $entry = Get-RegisteredProfile $config $Profile
        if (!$tested -and $entry.Initial -ne 'started' -and $Command -eq 'launch') {
            throw 'Cannot initialize profiles on this untested Orca version.'
        }
        if ($save) { Save-ProfileConfig $context $config }
        if ($Command -eq 'shortcut') {
            if (!$ShortcutDirectory) { $ShortcutDirectory = [Environment]::GetFolderPath('DesktopDirectory') }
            New-OrcaShortcut $context $config $entry $ShortcutDirectory
        } else {
            Start-RegisteredProfile $context $config $entry
        }
    }
} finally { $lock.Dispose() }
