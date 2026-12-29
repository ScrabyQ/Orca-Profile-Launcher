# Orca Profile Launcher for Windows

An **unofficial** PowerShell launcher for [Orca Desktop](https://github.com/stablyai/orca). Run named profiles side by side with one installation. Personal keeps the original Orca data directory. Each additional profile gets a separate Electron `userData` directory, runtime and mobile identity.

**Before using a second account**, add and select a managed Codex account inside that profile. Until then, System Default can reach the same `~/.codex` as Personal. Profiles under one Windows login share filesystem permissions. Use separate Windows accounts or machines where policy requires a security boundary.

## Install

1. Install Orca Desktop separately. This project ships no Orca software.
2. Clone this repository or extract the entire source tree to a stable, trusted local folder. Keep `Start-Orca.ps1` and `lib` together. Open PowerShell in that folder.
3. Review the source and follow your organization's PowerShell policy. If downloaded scripts are blocked, use your approved signing or unblocking process. The launcher leaves execution policy, startup items, file associations and the installed Orca shortcut alone.
4. Check the detected executable and package version.

```powershell
.\Start-Orca.ps1 list -Verbose
```

The launcher looks in local and system program folders, Windows app and uninstall registrations, and the installation containing Orca's bundled CLI. If discovery is ambiguous, specify the trusted **desktop** executable. The CLI in `resources\bin` cannot launch a desktop profile this way.

```powershell
$desktopExe = Join-Path $env:LOCALAPPDATA 'Programs\orca\Orca.exe'
.\Start-Orca.ps1 list -ExePath $desktopExe -Verbose
.\Start-Orca.ps1 create -Profile 'Team A' -ExePath $desktopExe
```

`list` only inspects the selection. A successful `create`, `shortcut` or `launch` saves the executable path locally. Use `-ExePath` again if the installation moves.

## Quick start

Personal is built in. Create each extra profile once. A plain `create` leaves its new directory empty. On first launch the tool seeds just the local machine name and conservative settings, then Orca initializes its own files.

```powershell
.\Start-Orca.ps1 create -Profile Work
.\Start-Orca.ps1 create -Profile 'Design Lab'
.\Start-Orca.ps1 create -Profile 'Команда 2'
.\Start-Orca.ps1 shortcut -Profile Personal
.\Start-Orca.ps1 shortcut -Profile Work
.\Start-Orca.ps1 launch -Profile Personal
.\Start-Orca.ps1 -Profile Work
.\Start-Orca.ps1 list | Format-Table Name,Running,PID,Port,Identity,UserData
```

| Command | Behavior |
| --- | --- |
| `list` or no arguments | Show local paths, desktop PID, advertised WebSocket port and identity checks. |
| `create -Profile NAME` | Register a new directory. Existing names and directories are never adopted or replaced. |
| `launch -Profile NAME` | Start Orca with `--user-data-dir="<absolute path>"`. If a matching runtime already exists, return its status. |
| `shortcut -Profile NAME` | Create `Orca NAME.lnk` on the current desktop. Use `-ShortcutDirectory` for another existing folder. Identical links are reusable. Conflicting links are refused. |

Names accept 1–48 Unicode letters, digits, combining marks, spaces, dots, hyphens and underscores. Start with a letter or digit. Windows device names, trailing spaces or dots, consecutive dots, path separators and case-insensitive duplicates are rejected. Use normalized Unicode names.

Storage defaults to `%LOCALAPPDATA%\OrcaProfiles`. Pass the same `-ProfilesRoot` on each command for a different local store. Shortcuts remember it. Choose a **private, dedicated** directory outside your checkout, home configuration, cloud sync and project folders. Each store checks its own registrations, including Personal. Fixed local drives and paths up to 240 characters are supported. Avoid short aliases, redirected folders, junctions, symbolic links and deep roots. Shortcuts also reject `%` in arguments.

## Optional offline import

For a new profile that should look familiar, quit the source Orca normally and wait for it to finish saving. Back up important data separately. These examples create two new profiles.

```powershell
.\Start-Orca.ps1 create -Profile Reading -CopySettingsFrom Personal
.\Start-Orca.ps1 create -Profile 'Client Lab' -CopySettingsFrom Personal -IncludeProjects
```

- `-CopySettingsFrom` reads the **active internal profile** of a registered, closed source. It selects bounded display settings, including theme, language, cursor, typography, editor and sidebar preferences.
- `-IncludeProjects` also registers accessible local Git and folder paths, simple labels, colors, group relationships and ordering with fresh IDs. Folder-scan groups become manual groups. Missing, remote, linked and unsupported locations are skipped. Project files stay where they are. Both profiles can edit the **same checkout**. Hide unwanted entries in Orca and avoid deleting files or worktrees from a shared checkout.
- Credentials, account selections, browser state, private keys, mobile pairings, host IDs, Relay state, hooks, shell commands, MCP definitions, agent trust, SSH targets, AI Vault, chat and terminal history, tabs, active sessions, bots and automations are excluded. Review other features and reconnect services manually. Repository files and system-wide agent configuration may still supply integrations.
- The importer takes deny-write handles, refuses a runtime or SQLite sidecars, and reads only designated documents using Windows `winsqlite3.dll` in read-only immutable mode. It checks the source profile ID, schema, document version and checksum. Unsupported split documents fail closed. No recursive copy, database write, backup export or credential transfer occurs.
- The new profile receives a fresh `profiles\local-default\orca-data.json`. Orca's own first-load migration creates SQLite. The launcher checks the initial file digest and directory contents before starting. Never use copied `userData`, delete a WAL or lock to force an import, or hand-edit a live database.

## Accounts and shared resources

1. In Personal, leave your existing selection alone. In the new profile, verify **Share Codex history across accounts** and **Switch accounts automatically** are off. The initial settings also disable automatic native chat resumption and agent status hooks. The launcher does not continually enforce settings.
2. Open Orca's account settings, add a separate managed Codex account, complete sign-in and select it for the Windows host. Review MCP servers, skills, hooks, subscriptions, project permissions and any organization restrictions **before launching an agent**.
3. Open a fresh terminal and a new native chat in a harmless test folder. Check the displayed account, usage plan and history in each surface. Existing terminals may retain their prior selection. A terminal environment check alone cannot establish chat isolation.
4. Inside the appropriate Orca PowerShell terminal, inspect `$env:ORCA_USER_DATA_PATH` and `$env:CODEX_HOME`. If the bundled CLI is available, check `(orca status --json | ConvertFrom-Json).result.app.pid` against `list`. Outside Orca the CLI normally targets Personal. Avoid sharing raw CLI output or runtime files.

The child process receives its own `ORCA_USER_DATA_PATH`. The launcher clears inherited Orca routing and test variables. Additional profiles also drop inherited `OPENAI_*` and `CODEX_*` variables. Personal retains a user-defined `CODEX_HOME` unless marked by Orca as a managed override. The launcher never assigns a replacement `CODEX_HOME` or changes global variables.

Orca resolves managed Codex homes under the selected `userData\codex-accounts`. The Windows home, `~/.codex`, `~/.orca`, `~/.claude`, Git and SSH credentials, other providers, shell startup scripts, WSL, plugins and working trees can remain shared. Orca itself may mirror system config or link resources such as skills, hooks, rules and plugins into managed homes. Review global settings before changing or removing anything.

## Orca Mobile

1. Launch both profiles and run `list`. Wait for separate ports and `Distinct` identities. `Pending` means an installation ID or public key is missing. `Present` means a complete identity has no second complete identity for comparison. `Distinct` compares available installation IDs and public keys in this store. It does not verify a phone or Relay registration.
2. In each window open **Settings → Remote hosts → Machine name**. Choose recognizable names. The launcher seeds `Orca NAME` for extra profiles and never renames Personal.
3. For each host separately, open **Settings → Mobile** or the desktop pairing flow. Choose **Local only** with a reachable LAN address, or sign into Orca on that host for **Relay**. Follow workplace policy. Generate a fresh QR code or pairing code, use **Pair** on the phone and verify the host name. Keep the codes private. Repeat for the other window only if needed. Revoke unused devices from that host's Mobile settings.
4. Keep each host running. Desktop Orca can listen on loopback before pairing. The tested build normally tries `6768`, reserves `6769` for development, and can remember a fallback such as `6770`. Port availability can change. The launcher sets no port, firewall rule or public forwarding.

See [Orca Mobile](https://orca.dev/docs/mobile) and [host identity on copied machines](https://orca.dev/docs/remote-servers#copies-of-a-machine-image). The launcher never resets identity or performs a sign-in or pairing.

## Compatibility and diagnostics

| Environment | Evidence |
| --- | --- |
| Windows 11 Pro x64, Windows PowerShell 5.1 and PowerShell 7.7 | Offline tests on both hosts. Desktop and shortcut checks with Orca 1.4.326. |
| Windows 10 and other PowerShell 7 releases | Design targets. No live verification on these systems. |
| Other Orca builds | Discovery and inspection only by default. Import and first initialization require 1.4.326. For an already initialized profile, review the new build before using `launch -AllowUntestedVersion`. Shortcuts do not opt in. |

The detected version comes from the packaged manifest, since Windows file properties may report a shorter version. This project depends on internal formats. In particular, see upstream [Windows startup](https://github.com/stablyai/orca/blob/v1.4.326/src/main/startup/windows-startup/windows-app-data-path.ts), [profile migration](https://github.com/stablyai/orca/blob/v1.4.326/src/main/persistence/profile-state/startup/profile-state-migration.ts), [Codex routing](https://github.com/stablyai/orca/blob/v1.4.326/src/main/runtime/agent-session/environment/structured-agent-account-home.ts) and [port selection](https://github.com/stablyai/orca/blob/v1.4.326/src/main/runtime/rpc/transports/websocket/ws-fallback-port-store.ts).

Run the offline suite from the source directory. It uses synthetic data, temporary files, a junction and a Windows shortcut. It never launches Orca. The importer and shortcut creator use `Add-Type` and require a host that allows it.

```powershell
powershell.exe -NoProfile -File .\tests\Run.ps1
pwsh.exe -NoProfile -File .\tests\Run.ps1
```

In a Git checkout, run `.\tests\SourceAudit.ps1` after staging changes. It checks the index against a source-only file list and looks for common credential and personal-path patterns without printing matches. Review the diff yourself as well. Keep real screenshots, profile files and logs out of the repository.

## FAQ

**Will launching the installed Orca shortcut open Work?**

The vendor shortcut still opens the original profile. Use the named shortcuts to choose. Multiple windows within a single Orca profile can share accounts and mobile identity.

**Why did a shortcut close immediately?**

Run `.\Start-Orca.ps1 launch -Profile Work -Verbose` in an open console. Check execution policy, package version, file permissions and paths. Shortcuts use the system Windows PowerShell executable. If the repository moved, remove only the old launcher links and recreate them.

**What if two profiles report a collision?**

Stop using the affected copy. Check paths and the source of the data. Keep the original intact and create a fresh profile with a new name. Never share or post `orca-runtime.json`, `orca-e2ee-keypair.json` or an entire profile for troubleshooting.

**Can I run a second account safely on an untrusted computer?**

Anyone with access as your Windows user may reach both profiles. Follow the access rules for each account and use a separate OS boundary if necessary.

## Uninstall and rollback

1. Finish active work. Revoke unwanted mobile access and sign out of extra accounts in the appropriate profile. Quit those windows normally.
2. Remove only the shortcuts this tool created. The original Orca shortcut and `%APPDATA%\orca` remain in place.
3. The default launcher directory contains `launcher.json`, `launcher.lock` and extra profile folders. Move the entire dedicated store to a private archive if you need to preserve it. Check for remaining daemons, junctions and shared resources before removing any files. Never recursively follow links into `~/.codex` or a project.
4. Remove this source tree when no shortcuts depend on it. Launch Orca normally. No registry cleanup, policy change or restoration of Personal is required.

## License

[MIT](LICENSE) covers this launcher's source. Orca is a separate project. This tool is unaffiliated with and unsupported by the Orca maintainers.
