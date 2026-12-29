#requires -Version 5.1
# Inspect exactly the Git index, including staged blobs that differ from disk.
Set-StrictMode -Version Latest
$ErrorActionPreference = 'Stop'
Push-Location (Split-Path $PSScriptRoot -Parent)
try {
    $expected = @(
        '.gitattributes','.gitignore','.github/workflows/windows.yml','LICENSE','README.md','Start-Orca.ps1',
        'lib/Paths.ps1','lib/Profiles.ps1','lib/Runtime.ps1','lib/Import.ps1','lib/ReadOnlySqlite.cs',
        'lib/Shortcut.cs','tests/Run.ps1','tests/Fixture.cs','tests/SourceAudit.ps1'
    )
    $tracked = @(git ls-files --cached)
    if ($LASTEXITCODE -ne 0 -or (Compare-Object $expected $tracked -CaseSensitive)) {
        throw 'Unexpected or missing repository files. Review the index against the source-only manifest.'
    }
    $patterns = @(
        '(?i)[a-z]:[\\/]users[\\/][^\\/\s]+[\\/]',
        '(?i)[a-z0-9._%+-]+@[a-z0-9.-]+\.[a-z]{2,}',
        '-----BEGIN (?:OPENSSH |RSA |EC |ENCRYPTED )?PRIVATE KEY-----',
        '(?i)(?:sk-[a-zA-Z0-9_-]{20,}|gh[pousr]_[a-zA-Z0-9]{30,}|github_pat_[a-zA-Z0-9_]{35,})',
        '(?i)orca://pair\?',
        '(?i)["''](?:authToken|refresh_token|access_token|secretKeyB64|publicKeyB64|installationId|tokenHash)["'']\s*:\s*["''][^"'']+',
        'eyJ[A-Za-z0-9_-]{10,}\.[A-Za-z0-9_-]{10,}\.[A-Za-z0-9_-]{10,}'
    )
    foreach ($file in $tracked) {
        $mode = git ls-files --stage -- $file
        if ($LASTEXITCODE -ne 0 -or $mode -notmatch '^100(644|755) ') { throw "Non-regular file in index: $file" }
        $length = git cat-file -s ":$file"
        if ($LASTEXITCODE -ne 0 -or [long]$length -gt 262144) { throw "Unexpected source size: $file" }
        $lines = @(git show --no-textconv ":$file")
        if ($LASTEXITCODE -ne 0) { throw "Could not read staged source: $file" }
        $text = $lines -join [Environment]::NewLine
        if ($text.Contains([char]0)) { throw "Binary data in index: $file" }
        foreach ($pattern in $patterns) {
            if ($text -cmatch $pattern) { throw "Possible private material in $file. Review locally without printing the match." }
        }
    }
    "PASS - $($tracked.Count) source files in the Git index. Review changes manually before publishing."
} finally { Pop-Location }
