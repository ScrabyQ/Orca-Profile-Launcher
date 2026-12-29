function Get-ProfileStatus($Config) {
    $seen = @{}
    $rows = foreach ($p in $Config.Profiles) {
        $values = @{}
        $port = $null
        $running = $false
        $processId = $null
        $root = Get-SafePath $p.UserData
        $installFile = Get-SafePath "$root\host-installation.json"
        $keyFile = Get-SafePath "$root\orca-e2ee-keypair.json"
        $runtimeFile = Get-SafePath "$root\orca-runtime.json"
        if ([IO.File]::Exists($installFile)) {
            $id = (Read-PrivateJson $installFile 4096).installationId
            if ($id -isnot [string] -or $id -notmatch '^[a-f0-9]{8}(?:-[a-f0-9]{4}){3}-[a-f0-9]{12}$') {
                throw 'Malformed host identity. Do not copy or reset identity files.'
            }
            $values.Host = $id
        }
        if ([IO.File]::Exists($keyFile)) {
            $public = (Read-PrivateJson $keyFile 8192).publicKeyB64
            try {
                if ($public -isnot [string] -or [Convert]::FromBase64String($public).Length -ne 32) { throw 'Invalid key' }
                $values.Pairing = [BitConverter]::ToString([Convert]::FromBase64String($public))
            } catch { throw 'Malformed Orca pairing identity.' }
        }
        if ([IO.File]::Exists($runtimeFile)) {
            $meta = Read-PrivateJson $runtimeFile 65536
            if (($meta.pid -isnot [int] -and $meta.pid -isnot [long]) -or $meta.pid -lt 1 -or $meta.pid -gt [int]::MaxValue) {
                throw 'Invalid runtime PID.'
            }
            $proc = Get-Process -Id $meta.pid -ErrorAction SilentlyContinue
            if ($proc -and $proc.Path -ieq $Config.ExePath) {
                $running = $true
                $processId = $proc.Id
                if ($meta.runtimeId -isnot [string] -or
                    $meta.runtimeId -notmatch '^[a-f0-9]{8}(?:-[a-f0-9]{4}){3}-[a-f0-9]{12}$') { throw 'Invalid runtime ID.' }
                $values.Runtime = $meta.runtimeId
                $values.Process = $processId
                foreach ($transport in $meta.transports) {
                    if ($transport.kind -eq 'named-pipe') {
                        $expectedPipe = '\\.\pipe\orca-' + $processId + '-' + $meta.runtimeId.Substring(0,4)
                        if ($values['Pipe'] -or $transport.endpoint -cne $expectedPipe) { throw 'Invalid local pipe.' }
                        $values.Pipe = $transport.endpoint
                    }
                    if ($transport.kind -eq 'websocket') {
                        if ($port -or $transport.endpoint -notmatch '^wss?://[^/]+:(\d{1,5})/?$') { throw 'Invalid WebSocket endpoint.' }
                        $port = [int]$Matches[1]
                        if ($port -lt 1 -or $port -gt 65535) { throw 'Invalid Orca port.' }
                        $values.Port = $port
                    }
                }
                if (!$values['Pipe']) { throw 'Missing runtime pipe. Wait for Orca to finish starting.' }
            }
        }
        foreach ($kind in $values.Keys) {
            $key = "$kind/$($values[$kind])"
            if ($seen.ContainsKey($key)) { throw "Duplicate $kind identity or endpoint in '$($seen[$key])' and '$($p.Name)'. Stop and inspect the profiles." }
            $seen[$key] = $p.Name
        }
        $identity = 'Pending'
        if ($values['Host'] -and $values['Pairing']) { $identity = 'Present' }
        [pscustomobject]@{
            Name = $p.Name; Running = $running; PID = $processId; Port = $port
            Identity = $identity; UserData = $p.UserData
        }
    }
    if (@($rows | Where-Object Identity -eq 'Present').Count -gt 1) {
        foreach ($row in $rows) { if ($row.Identity -eq 'Present') { $row.Identity = 'Distinct' } }
    }
    return $rows
}

function New-OrcaStartInfo([string]$ExePath, $Profile) {
    $path = Get-SafePath $Profile.UserData
    $info = [Diagnostics.ProcessStartInfo]::new()
    $info.FileName = Get-SafePath $ExePath
    $info.WorkingDirectory = [IO.Path]::GetDirectoryName($info.FileName)
    $info.UseShellExecute = $false
    $info.Arguments = '--user-data-dir="' + $path + '"'
    # Do not inherit a calling Orca terminal's routing, test switches or account.
    Set-OrcaChildEnvironment $info.EnvironmentVariables $Profile.Name $path
    return $info
}

function Set-OrcaChildEnvironment($Child, [string]$Name, [string]$Path) {
    # Preserve a deliberate system-default override for Personal, but never a
    # selected managed home inherited through another Orca terminal.
    $fromOrca = $child.ContainsKey('ORCA_CODEX_HOME') -and $child.ContainsKey('CODEX_HOME') -and
        $child['ORCA_CODEX_HOME'] -eq $child['CODEX_HOME']
    foreach ($key in @($child.Keys)) {
        if ($key -like 'ORCA_*' -or $key -eq 'ELECTRON_RUN_AS_NODE' -or
            ($fromOrca -and $key -eq 'CODEX_HOME') -or
            ($Name -ne 'Personal' -and $key -match '^(OPENAI_|CODEX_)')) {
            $child.Remove($key)
        }
    }
    $child['ORCA_USER_DATA_PATH'] = $path
}

function Start-RegisteredProfile($Context, $Config, $Profile) {
    $rows = @(Get-ProfileStatus $Config)
    $row = $rows | Where-Object Name -eq $Profile.Name
    if ($row.Running) {
        Write-Verbose 'Already running. No second process started.'
        return $row
    }
    $info = New-OrcaStartInfo $Config.ExePath $Profile
    Assert-InitialDirectory $Profile
    if ($Profile.Initial -eq 'empty') {
        $Profile.Initial = Write-InitialState $Profile.UserData (New-InitialState $Profile.Name)
        Save-ProfileConfig $Context $Config
        Assert-InitialDirectory $Profile
    }
    $process = [Diagnostics.Process]::Start($info)
    if (!$process) { throw 'Windows did not start Orca.' }
    if ($Profile.Initial -ne 'started') {
        $Profile.Initial = 'started'
        Save-ProfileConfig $Context $Config
    }
    # Keep the launcher lock through runtime publication. Electron still has
    # its own per-userData lock for starts outside this tool.
    $timer = [Diagnostics.Stopwatch]::StartNew()
    do {
        Start-Sleep -Milliseconds 400
        $current = Get-ProfileStatus $Config | Where-Object Name -eq $Profile.Name
        if ($current.Running) { return $current }
        if ($process.HasExited -and $timer.Elapsed.TotalSeconds -ge 5) { break }
    } while ($timer.Elapsed.TotalSeconds -lt 30)
    throw 'Orca did not publish a live runtime in time. Check its window and run list. No process has been stopped.'
}

function New-OrcaShortcut($Context, $Config, $Profile, [string]$Directory) {
    $directory = Get-SafePath $Directory
    if (![IO.Directory]::Exists($directory)) { throw 'Choose an existing shortcut directory.' }
    $file = Get-SafePath "$directory\Orca $($Profile.Name).lnk"
    foreach ($excluded in $Context.Personal,$Context.Root,([Environment]::GetFolderPath('Startup')),([Environment]::GetFolderPath('CommonStartup'))) {
        if ($excluded -and (Test-PathOverlap $file $excluded)) { throw 'Store shortcuts outside profile data and Startup folders.' }
    }
    $hostPath = Get-SafePath "$env:SystemRoot\System32\WindowsPowerShell\v1.0\powershell.exe"
    $arguments = '-NoLogo -NoProfile -File "' + $Context.ScriptPath + '" launch -Profile "' +
        $Profile.Name + '" -ProfilesRoot "' + $Context.Root + '"'
    if ($arguments.Contains('%') -or $arguments.Length -gt 950) { throw 'Unsupported shortcut path or argument length.' }
    if (!('OrcaProfiles.Shortcut' -as [type])) {
        Add-Type -Path (Join-Path $PSScriptRoot 'Shortcut.cs') -ErrorAction Stop
    }
    if ([IO.File]::Exists($file)) {
        $link = [OrcaProfiles.Shortcut]::Read($file)
        if ($link[0] -ine $hostPath -or $link[1] -cne $arguments) {
            throw 'A different shortcut already exists. Move it before retrying.'
        }
        return $file
    }
    [OrcaProfiles.Shortcut]::Create($file, $hostPath, $arguments,
        [IO.Path]::GetDirectoryName($Context.ScriptPath), $Config.ExePath, "Launch Orca with the $($Profile.Name) profile")
    return $file
}
