# All public paths are fully qualified, local Windows paths. No wildcard expansion.
function Assert-ProfileName([string]$Name) {
    if ($Name.Length -gt 48 -or $Name -notmatch '^[\p{L}\p{Nd}][\p{L}\p{M}\p{Nd} _.-]*$' -or
        $Name -match '[ .]$|\.\.' -or !$Name.IsNormalized() -or
        $Name -match '^(CON|PRN|AUX|NUL|COM[0-9]|LPT[0-9]) *(?:\.|$)') {
        throw 'Invalid name. Use 1-48 letters, digits, spaces, dots, underscores or hyphens. Start with a letter or digit and avoid Windows device names.'
    }
}

function Get-SafePath([string]$Path) {
    $Path = $Path.Replace('/', '\')
    if ($Path -notmatch '^[a-zA-Z]:\\[^\\]' -or $Path.Length -gt 240 -or
        $Path.Substring(2) -match '[:*?"<>|\x00-\x1f]|\\\\|\\(?:CON|PRN|AUX|NUL|COM[0-9\u00b9\u00b2\u00b3]|LPT[0-9\u00b9\u00b2\u00b3]) *(?:\.|\\|$)|[ .](?:\\|$)') {
        throw 'Expected an absolute local path with valid components (up to 240 characters).'
    }
    $full = [IO.Path]::GetFullPath($Path).TrimEnd('\')
    $drive = [IO.DriveInfo]::new([IO.Path]::GetPathRoot($full))
    if ($drive.DriveType -ne [IO.DriveType]::Fixed) { throw 'Only fixed local drives are supported.' }
    $current = $drive.RootDirectory.FullName
    foreach ($part in $full.Substring(3).Split('\')) {
        $current = [IO.Path]::Combine($current, $part)
        try { $attr = [IO.File]::GetAttributes($current) }
        catch [IO.FileNotFoundException] { break }
        catch [IO.DirectoryNotFoundException] { break }
        if ($attr -band [IO.FileAttributes]::ReparsePoint) {
            throw 'A path contains a junction, symbolic link or other reparse point.'
        }
        if ($part -match '~[0-9]') { throw 'Use the long Windows path instead of a short alias.' }
    }
    return $full
}

function Test-PathOverlap([string]$First, [string]$Second) {
    $comparison = [StringComparison]::OrdinalIgnoreCase
    return ($First + '\').StartsWith($Second + '\', $comparison) -or
           ($Second + '\').StartsWith($First + '\', $comparison)
}

function Read-PrivateJson([string]$Path, [int]$MaxBytes = 1048576) {
    $Path = Get-SafePath $Path
    try {
        $info = [IO.FileInfo]::new($Path)
        if ($info.Length -lt 2 -or $info.Length -gt $MaxBytes) { throw 'Invalid size' }
        $json = [IO.File]::ReadAllText($Path, [Text.UTF8Encoding]::new($false,$true))
        if ($json.TrimStart()[0] -ne '{') { throw 'Object expected' }
        return ($json | ConvertFrom-Json -ErrorAction Stop)
    } catch { throw ('Cannot safely read ' + [IO.Path]::GetFileName($Path) + '. Check its size, encoding and JSON syntax.') }
}

function Get-Field($Object, [string]$Key) {
    if ($null -ne $Object) {
        $field = $Object.PSObject.Properties[$Key]
        if ($null -ne $field) { return $field.Value }
    }
}

function Write-NewJson([string]$Path, $Value) {
    $bytes = [Text.UTF8Encoding]::new($false).GetBytes(($Value | ConvertTo-Json -Depth 15))
    $stream = [IO.File]::Open($Path, 'CreateNew', 'Write', 'None')
    try { $stream.Write($bytes, 0, $bytes.Length); $stream.Flush($true) }
    finally { $stream.Dispose() }
}

function Get-OrcaPackageVersion([string]$Archive) {
    # Explorer's ProductVersion can omit the patch release. Read the packaged
    # manifest directly without executing a CLI found in the caller's PATH.
    $reader = [IO.BinaryReader]::new([IO.File]::OpenRead($Archive))
    try {
        if ($reader.ReadUInt32() -ne 4) { throw 'Invalid ASAR header.' }
        $start = 8L + $reader.ReadUInt32()
        $null = $reader.ReadUInt32()
        $length = $reader.ReadUInt32()
        if ($length -gt 16777216 -or $start -lt ($length + 16) -or $start -gt ($length + 20)) {
            throw 'Invalid ASAR header size.'
        }
        $header = [Text.Encoding]::UTF8.GetString($reader.ReadBytes($length))
        $pattern = '"package\.json":\{"size":(\d+),"offset":"(\d+)"'
        foreach ($match in [regex]::Matches($header, $pattern)) {
            $count = [int]$match.Groups[1].Value
            $offset = $start + [long]$match.Groups[2].Value
            if ($count -gt 1048576 -or ($offset + $count) -gt $reader.BaseStream.Length) { continue }
            $reader.BaseStream.Position = $offset
            $manifest = [Text.Encoding]::UTF8.GetString($reader.ReadBytes($count)) | ConvertFrom-Json
            if ((Get-Field $manifest 'name') -ceq 'orca' -and
                (Get-Field $manifest 'version') -cmatch '^\d+\.\d+\.\d+([+-][A-Za-z0-9.-]+)?$') {
                return $manifest.version
            }
        }
        throw 'Cannot find the Orca package version.'
    } finally { $reader.Dispose() }
}

function Get-OrcaInstall([string]$ExePath) {
    $exe = Get-SafePath $ExePath
    if ([IO.Path]::GetFileName($exe) -ine 'Orca.exe' -or ![IO.File]::Exists($exe)) {
        throw 'Specify an existing desktop Orca.exe with -ExePath.'
    }
    $info = [Diagnostics.FileVersionInfo]::GetVersionInfo($exe)
    if ($info.ProductName -ine 'Orca' -or $info.CompanyName -ine 'stablyai') {
        throw 'This is not a recognized stablyai Orca desktop executable.'
    }
    $archive = Get-SafePath ([IO.Path]::Combine([IO.Path]::GetDirectoryName($exe),'resources','app.asar'))
    try { $version = Get-OrcaPackageVersion $archive }
    catch { throw 'Cannot identify the desktop package in resources\app.asar. Do not select the CLI in resources\bin.' }
    return [pscustomobject]@{ ExePath = $exe; Version = $version }
}

function Find-OrcaInstall([string]$ExePath) {
    if ($ExePath) { return Get-OrcaInstall $ExePath }
    $candidates = @(
        [IO.Path]::Combine([Environment]::GetFolderPath('LocalApplicationData'), 'Programs','orca','Orca.exe')
        foreach ($base in @($env:ProgramW6432,$env:ProgramFiles,[Environment]::GetEnvironmentVariable('ProgramFiles(x86)'))) {
            if ($base) { [IO.Path]::Combine($base,'Orca','Orca.exe') }
        }
        foreach ($hive in 'HKCU:', 'HKLM:') {
            $key = "$hive\Software\Microsoft\Windows\CurrentVersion"
            $entry = Get-Item -LiteralPath "$key\App Paths\Orca.exe" -ErrorAction SilentlyContinue
            if ($entry) { $entry.GetValue('') }
            foreach ($item in (Get-ItemProperty "$key\Uninstall\*" -ErrorAction SilentlyContinue)) {
                if ((Get-Field $item 'DisplayName') -eq 'Orca' -and (Get-Field $item 'InstallLocation')) {
                    [IO.Path]::Combine($item.InstallLocation,'Orca.exe')
                }
            }
        }
        foreach ($cli in (Get-Command orca.exe -CommandType Application -All -ErrorAction SilentlyContinue)) {
            if ($cli.Source -match '^(.*)\\resources\\bin\\orca\.exe$') { $Matches[1] + '\Orca.exe' }
        }
    )
    $found = @(foreach ($path in ($candidates | Where-Object { $_ } | Sort-Object -Unique)) {
        if ([IO.File]::Exists($path)) { try { Get-OrcaInstall $path } catch { continue } }
    })
    if ($found.Count -ne 1) { throw 'Could not identify one desktop installation. Specify -ExePath with the full path to Orca.exe.' }
    return $found[0]
}
