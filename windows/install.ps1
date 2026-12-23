<#
Windows bootstrap: Git, this repo, the apps under `windows:` in packages.yaml (winget), WSL2 + a chosen
Debian/Ubuntu distro, then clones this repo inside WSL and runs install.cmd there (linux/install.sh).
From a clone: install.cmd in the repo root runs this script.

Fresh machine (any PowerShell window):
  irm https://raw.githubusercontent.com/spanthetree/dotfiles/main/windows/install.ps1 -OutFile $env:TEMP\dotfiles.ps1
  powershell -ExecutionPolicy Bypass -File $env:TEMP\dotfiles.ps1

Re-running is safe. If enabling WSL needs a reboot, setup resumes after you sign in again.

Uninstall: install.cmd --uninstall (or -Uninstall; --yes / -Yes skips the questions). Runs the Linux uninstall in each
WSL distro that has ~/dotfiles, then undoes what only this script did. WSL and its distros stay, unless
--remove-wsl (-RemoveWsl): it then also deletes those distros, with all their files, and WSL itself if no other distro uses it.
#>
[CmdletBinding(PositionalBinding = $false)]
param([string]$Distro, [switch]$Uninstall, [switch]$Yes, [switch]$RemoveWsl, [Parameter(ValueFromRemainingArguments)][string[]]$Rest)
# install.cmd passes Linux-style flags through
if ($Rest -contains '--uninstall') { $Uninstall = [switch]$true }
if ($Rest -contains '--yes') { $Yes = [switch]$true }
if ($Rest -contains '--remove-wsl') { $RemoveWsl = [switch]$true }
if ($Rest -contains '--sshconfig' -or ($Rest -like '--sshconfig=*')) {   # converts into WSL's ~/.ssh
  Write-Host 'install.cmd --sshconfig runs inside WSL: open your distro and run'
  Write-Host '  ~/dotfiles/install.cmd --sshconfig /mnt/c/Users/<you>/AppData/Roaming/VanDyke/Config/Sessions   (or an XML export)'
  return
}
if ($Rest -contains '--check') {   # the check is Linux-side: run it there (it also checks the Windows apps from WSL)
  Write-Host 'install.cmd --check runs inside WSL: open your distro and run ~/dotfiles/install.cmd --check'
  return
}

$ErrorActionPreference = 'Stop'
$RepoUrl   = 'https://github.com/spanthetree/dotfiles.git'
$WslClone  = '~/Software/' + ($RepoUrl -replace '^https://|\.git$')   # ghq's layout; ~/dotfiles links to it
$WinClone  = Join-Path $env:USERPROFILE 'dotfiles'
$RunOnce   = 'HKCU:\Software\Microsoft\Windows\CurrentVersion\RunOnce'
$env:WSL_UTF8 = '1'   # wsl.exe prints UTF-16 otherwise

function Log([string]$m) { Write-Host "==> $m" -ForegroundColor Magenta }

# Runs a native command whose stderr is redirected. Windows PowerShell 5.1 turns redirected stderr into a terminating
# error under 'Stop', so e.g. wsl.exe's "not installed" message on a fresh machine would end the script.
function Invoke-Native([scriptblock]$Cmd) { $ErrorActionPreference = 'Continue'; & $Cmd }

function Test-Admin {
  $id = [Security.Principal.WindowsIdentity]::GetCurrent()
  ([Security.Principal.WindowsPrincipal]$id).IsInRole([Security.Principal.WindowsBuiltInRole]::Administrator)
}

function Update-SessionPath {
  $env:Path = [Environment]::GetEnvironmentVariable('Path', 'Machine') + ';' + [Environment]::GetEnvironmentVariable('Path', 'User')
}

# Apps this installer installed; packages.py (via install.sh in WSL) uninstalls them when removed from packages.yaml
$Record = Join-Path $env:LOCALAPPDATA 'dotfiles\windows.installed'

function Install-WingetPackage([string]$Id) {
  Invoke-Native { winget list -e --id $Id --accept-source-agreements *> $null }
  if ($LASTEXITCODE -eq 0) { Log "$Id already installed"; return }
  Log "installing $Id"
  winget install -e --id $Id --silent --accept-source-agreements --accept-package-agreements | Out-Host
  if ($LASTEXITCODE -ne 0) { Write-Warning "$Id install failed (winget exit $LASTEXITCODE); install it by hand"; return }
  New-Item -ItemType Directory -Force (Split-Path $Record) | Out-Null
  if (-not ((Test-Path $Record) -and (Get-Content $Record) -contains $Id)) { Add-Content $Record $Id }
}

# YAML parser for packages.yaml (Windows PowerShell has none built in)
function Install-YamlModule {
  if (Get-Module -ListAvailable powershell-yaml) { return }
  Log 'installing PowerShell module powershell-yaml'
  Install-PackageProvider NuGet -MinimumVersion 2.8.5.201 -Scope CurrentUser -Force | Out-Null
  Install-Module powershell-yaml -Scope CurrentUser -Force
}

# entries under the `windows:` key of packages.yaml: an id, or a map with `id` (and `private`: Test-PrivateOk)
function Read-WindowsPackages([string]$Path) {
  Import-Module powershell-yaml
  foreach ($p in (ConvertFrom-Yaml (Get-Content $Path -Raw)).windows) {
    if ($p -is [string]) { [pscustomobject]@{ id = $p; private = $null } }
    else { [pscustomobject]@{ id = $p.id; private = $p.private } }
  }
}

# A `private:` app (holds private data, e.g. Beeper's chats): before installing it, windows/monitoring-check.ps1 looks
# for what could let someone else see that data (device management, endpoint security, DLP, screen monitoring,
# traffic inspection). Nothing found: install. Found: say what and ask (default no; -Yes means no). The answer is kept
# per app until the findings change, in private.json next to windows.installed (packages.py in WSL uses it too).
$PrivateAnswers = Join-Path $env:LOCALAPPDATA 'dotfiles\private.json'
function Test-PrivateOk([string]$Id, [string]$Why) {
  Invoke-Native { winget list -e --id $Id --accept-source-agreements *> $null }
  if ($LASTEXITCODE -eq 0) { return $true }   # already installed: nothing to decide
  [string[]]$found = @(& (Join-Path $WinClone 'windows\monitoring-check.ps1') | Where-Object { $_ } | Select-Object -Unique)
  if (-not $found.Count) { return $true }
  [Array]::Sort($found, [StringComparer]::Ordinal)   # the order packages.py keeps them in
  $answers = @{}
  if (Test-Path $PrivateAnswers) {
    (Get-Content $PrivateAnswers -Raw | ConvertFrom-Json).PSObject.Properties | ForEach-Object { $answers[$_.Name] = $_.Value }
  }
  $a = $answers[$Id]
  if ($a -and ((@($a.found) -join "`n") -eq ($found -join "`n"))) {
    if (-not $a.install) { Log "${Id}: not installed, as you chose (this machine is monitored; to be asked again, delete $PrivateAnswers)" }
    return [bool]$a.install
  }
  Write-Host "`n${Id}: $Why. This machine shows:" -ForegroundColor Yellow
  foreach ($f in $found) { Write-Host "    $f" }
  Write-Host ("Software like this can read this machine's files or record its screen, so whoever runs it (e.g. your " +
              'employer) could see them. Nothing found would be no proof either: agents can be hidden, or added later.')
  if ($Yes) { Write-Warning "${Id}: not installed (-Yes never says yes to this; re-run without it to choose)"; return $false }
  $ok = (Read-Host "Install $Id anyway? [y/N]") -match '^[yY]'
  $answers[$Id] = [pscustomobject]@{ found = $found; install = $ok }
  New-Item -ItemType Directory -Force (Split-Path $PrivateAnswers) | Out-Null
  ConvertTo-Json -InputObject $answers -Depth 4 | Set-Content $PrivateAnswers -Encoding UTF8
  return $ok
}

# Parses `wsl --list --online`; keeps Debian/Ubuntu only, since install.sh uses apt.
function ConvertFrom-WslOnline([string[]]$Lines) {
  $table = $false
  foreach ($l in $Lines) {
    if ($l -match '^\s*NAME\s+FRIENDLY NAME') { $table = $true; continue }
    if ($table -and $l -match '^\s*(\S+)\s+(.+?)\s*$') {
      $row = [pscustomobject]@{ Name = $Matches[1]; FriendlyName = $Matches[2] }
      if ($row.Name -match '^(Ubuntu|Debian)') { $row }
    }
  }
}

# Index of the newest "Ubuntu-NN.NN ... LTS" entry; 0 if there is none.
function Get-LatestLtsIndex($List) {
  $best = -1; $bestVer = [version]'0.0'
  for ($i = 0; $i -lt $List.Count; $i++) {
    if ($List[$i].FriendlyName -notmatch '\bLTS\b') { continue }
    if ($List[$i].Name -match '^Ubuntu-(\d+\.\d+)$') {   # last -match, so $Matches is this one
      $v = [version]$Matches[1]
      if ($v -gt $bestVer) { $best = $i; $bestVer = $v }
    }
  }
  return [Math]::Max(0, $best)
}

# The distro a re-run should use without asking: the one with ~/dotfiles, else the only Debian/Ubuntu one installed.
# $null when there's no such distro (ask then). Pure, for tests: Get-WslDistroChoice gathers its inputs.
function Resolve-InstalledDistro([string[]]$Installed, [string[]]$WithRepo) {
  $apt = @($Installed | Where-Object { $_ -match '^(Ubuntu|Debian)' })
  $repo = @($WithRepo | Where-Object { $apt -contains $_ })
  if ($repo.Count) { return $repo[0] }
  if ($apt.Count -eq 1) { return $apt[0] }
  return $null
}

# Debian/Ubuntu distros installed, and which of them have this repo; $null without WSL
function Get-WslDistroChoice {
  if (-not (Test-WslReady)) { return $null }
  $installed = @(Get-WslDistros | Where-Object { $_ -match '^(Ubuntu|Debian)' })
  $withRepo = @(foreach ($d in $installed) {
    Invoke-Native { wsl -d $d --cd ~ -e test -d dotfiles *> $null }
    if ($LASTEXITCODE -eq 0) { $d }
  })
  [pscustomobject]@{ Installed = $installed; Pick = (Resolve-InstalledDistro $installed $withRepo) }
}

# -Installed: choose among those (several, none with the repo); otherwise among the ones `wsl --list --online` offers
function Select-Distro([string[]]$Installed) {
  if ($Installed) {
    $list = @($Installed | ForEach-Object { [pscustomobject]@{ Name = $_; FriendlyName = "$_ (installed)" } })
  } else {
    $list = @(ConvertFrom-WslOnline (Invoke-Native { wsl --list --online 2>$null }))
  }
  if ($list.Count -eq 0) {   # offline or old wsl.exe
    $list = @(
      [pscustomobject]@{ Name = 'Ubuntu-24.04'; FriendlyName = 'Ubuntu 24.04 LTS' },
      [pscustomobject]@{ Name = 'Ubuntu-22.04'; FriendlyName = 'Ubuntu 22.04 LTS' },
      [pscustomobject]@{ Name = 'Debian';       FriendlyName = 'Debian GNU/Linux' })
  }
  $default = Get-LatestLtsIndex $list
  $what = if ($Installed) { 'Installed Linux distributions: which one gets the dotfiles?' } else { 'Linux distribution to install (Debian/Ubuntu; install.sh needs apt):' }
  Write-Host "`n$what"
  for ($i = 0; $i -lt $list.Count; $i++) {
    $mark = if ($i -eq $default) { ' (default)' } else { '' }
    Write-Host ("  {0,2}) {1}{2}" -f ($i + 1), $list[$i].FriendlyName, $mark)
  }
  while ($true) {
    $answer = Read-Host "Choose 1-$($list.Count) [$($default + 1)]"
    if ([string]::IsNullOrWhiteSpace($answer)) { return $list[$default].Name }
    $n = 0
    if ([int]::TryParse($answer, [ref]$n) -and $n -ge 1 -and $n -le $list.Count) { return $list[$n - 1].Name }
  }
}

# Installed distro names; none when WSL has none (it prints a message and fails then)
function Get-WslDistros {
  $names = @(Invoke-Native { wsl --list --quiet 2>$null })
  if ($LASTEXITCODE -ne 0) { return }
  $names | ForEach-Object { $_.Trim() } | Where-Object { $_ }
}

function Test-WslReady { Invoke-Native { wsl --status *> $null }; return ($LASTEXITCODE -eq 0) }

function Test-DistroInstalled([string]$Name) {
  return @(Invoke-Native { wsl --list --quiet 2>$null } | ForEach-Object { $_.Trim() }) -contains $Name
}

# YASB (a status bar) was dropped in 6.0.0; PowerToys' launcher has Alt-Space. Undo what this script set up for it:
# autostart, and YASB_CONFIG_HOME pointing at this clone. Uninstalling YASB itself is offered from WSL (packages.py).
function Remove-YasbSetup {
  if (-not [Environment]::GetEnvironmentVariable('YASB_CONFIG_HOME', 'User')) { return }
  [Environment]::SetEnvironmentVariable('YASB_CONFIG_HOME', $null, 'User')
  $env:YASB_CONFIG_HOME = $null
  $yasbc = Join-Path $env:ProgramFiles 'YASB\yasbc.exe'
  if (Test-Path $yasbc) { Invoke-Native { & $yasbc disable-autostart *> $null; & $yasbc stop *> $null } }
  Log 'YASB: autostart off, YASB_CONFIG_HOME removed (no longer part of these dotfiles)'
}

# TLS inspection (work laptops): a proxy re-signs HTTPS with the company's root, which Windows trusts and a new WSL
# distro doesn't, so cloning there fails. When the distro can't verify github.com, offer to copy the certificates
# Windows trusts it through (windows/tls-root.ps1: the root and any intermediates) into the distro, one file each.
# linux/install.sh does the same from WSL (same file names: TLS_SPLIT there), and its --uninstall removes them.
# (no double quotes: Windows PowerShell passes them to wsl.exe unescaped)
$WslTlsSplit = "rm -f /usr/local/share/ca-certificates/dotfiles-windows-*.crt; tr -d '\r' | awk " +
  "-v d=/usr/local/share/ca-certificates/dotfiles-windows- -v s=.crt '/-----BEGIN/ { n++; f = d n s } f { print > f }'"
function Add-WslTlsRoot([string]$Distro) {
  Invoke-Native { wsl -d $Distro -e curl -sS -o /dev/null https://github.com *> $null }
  if ($LASTEXITCODE -ne 60) { return }   # 60: certificate not trusted (else fine, offline, or no curl)
  $pem = @(& (Join-Path $WinClone 'windows\tls-root.ps1'))
  Write-Warning "$Distro can't verify github.com: this network re-signs HTTPS (TLS inspection). Windows trusts it through:"
  $b64 = ''
  foreach ($line in $pem) {
    if ($line -eq '-----BEGIN CERTIFICATE-----') { $b64 = '' }
    elseif ($line -eq '-----END CERTIFICATE-----') {
      Write-Host "    $(([Security.Cryptography.X509Certificates.X509Certificate2]::new([Convert]::FromBase64String($b64))).Subject)"
    } else { $b64 += $line }
  }
  if (-not $Yes -and (Read-Host "Trust them in $Distro too? [y/N]") -notmatch '^[yY]') {
    Write-Warning "not trusted: git and downloads in $Distro will fail on this network"; return
  }
  $pem | wsl -d $Distro -u root -e sh -c "$WslTlsSplit && update-ca-certificates >/dev/null 2>&1"
  if ($LASTEXITCODE -ne 0) { throw "could not add the certificates to $Distro" }
  Log "TLS: Windows' certificates trusted in $Distro"
}

# PowerToys (Alt-Space launcher and the rest) doesn't start after winget installs it, and only sets itself to start at
# sign-in once it has run. Start it if it isn't running, through Explorer: as the user, not as this admin script
# (an elevated PowerToys would keep that for good). linux/install.sh does the same from WSL.
function Start-PowerToys {
  if (Get-Process PowerToys -ErrorAction SilentlyContinue) { return }
  $exe = @((Join-Path $env:LOCALAPPDATA 'PowerToys\PowerToys.exe'), (Join-Path $env:ProgramFiles 'PowerToys\PowerToys.exe')) |
    Where-Object { Test-Path $_ } | Select-Object -First 1
  if (-not $exe) { return }
  Log 'PowerToys: starting it (from now on it starts at sign-in)'
  Start-Process explorer.exe -ArgumentList "`"$exe`""
}

# Start-menu shortcut for the wallpaper picker (windows/wallpapers.ps1), with a hotkey: shortcut hotkeys work from the Start menu
$WallpaperLink = Join-Path ([Environment]::GetFolderPath('Programs')) 'Wallpapers.lnk'
function Install-WallpaperShortcut {
  $lnk = (New-Object -ComObject WScript.Shell).CreateShortcut($WallpaperLink)
  $lnk.TargetPath = Join-Path $PSHOME 'powershell.exe'
  $lnk.Arguments = "-NoProfile -WindowStyle Hidden -ExecutionPolicy Bypass -File `"$WinClone\windows\wallpapers.ps1`""
  $lnk.Hotkey = 'Ctrl+Alt+W'
  $lnk.Description = 'Search Wallhaven and set the desktop wallpaper'
  $lnk.Save()
}

function Uninstall-Dotfiles {
  $flags = if ($Yes) { ' --yes' } else { '' }
  # 1. Inside WSL: links, packages, the Windows apps it recorded, Windows Terminal, .wslconfig
  $ours = @()
  if (Test-WslReady) {
    foreach ($d in Get-WslDistros) {
      Invoke-Native { wsl -d $d --cd ~ -e sh -c 'test -x ~/dotfiles/install.cmd' *> $null }
      if ($LASTEXITCODE -ne 0) { continue }
      $ours += $d
      Log "uninstalling inside $d"
      wsl -d $d --cd ~ -e bash -lc "~/dotfiles/install.cmd --uninstall$flags"
    }
  }

  # 2. YASB, from before 6.0.0
  Remove-YasbSetup

  # 2b. The wallpaper picker's shortcut (wallpapers it downloaded stay in Pictures\Wallpapers)
  if (Test-Path $WallpaperLink) { Remove-Item $WallpaperLink; Log 'Wallpapers shortcut removed' }

  # 3. Windows apps still recorded (no WSL, or not removed there); Git stays, like the other core packages
  $left = @(if (Test-Path $Record) { Get-Content $Record | Where-Object { $_ -and $_ -ne 'Git.Git' } })
  if ($left.Count) {
    Write-Host "`nWindows apps installed by dotfiles: $($left -join ', ')"
    if ($Yes -or (Read-Host 'Uninstall them? [y/N]') -match '^[yY]') {
      $kept = @(Get-Content $Record | Where-Object { $_ -eq 'Git.Git' })
      foreach ($id in $left) {
        Log "uninstalling $id"
        winget uninstall -e --id $id --accept-source-agreements | Out-Host
        if ($LASTEXITCODE -ne 0) { Write-Warning "$id uninstall failed; remove it by hand"; $kept += $id }
      }
      Set-Content $Record $kept
    }
  }

  # 3b. The answers for private apps (asked again on a new install)
  Remove-Item $PrivateAnswers -ErrorAction SilentlyContinue

  # 4. A pending resume after a WSL reboot
  Remove-ItemProperty -Path $RunOnce -Name 'dotfiles-install' -ErrorAction SilentlyContinue

  # 5. --remove-wsl: the distros that had this repo, then WSL itself when no other distro is left
  if ($RemoveWsl -and (Test-WslReady)) {
    foreach ($d in $ours) {
      Write-Warning "$d will be deleted with ALL its files (home folder included)"
      if ($Yes -or (Read-Host "Delete $d? [y/N]") -match '^[yY]') { Log "deleting $d"; wsl --unregister $d | Out-Host }
    }
    $others = @(Get-WslDistros)
    if ($others.Count) {
      Write-Warning "WSL kept: other distros use it ($($others -join ', '))"
    } else {
      Log 'removing WSL'
      wsl --shutdown
      wsl --uninstall | Out-Host
      Disable-WindowsOptionalFeature -Online -FeatureName Microsoft-Windows-Subsystem-Linux -NoRestart -ErrorAction SilentlyContinue | Out-Null
      Write-Host 'Reboot to finish removing WSL. Virtual Machine Platform stays on: Docker Desktop and others use it.'
    }
  }

  Log 'done. Left for you:'
  Write-Host "  - delete the Windows clone: $WinClone"
  if (-not $RemoveWsl) { Write-Host '  - remove WSL too: install.cmd --uninstall --remove-wsl (deletes the distros that have the repo, with all their files)' }
}

function Main {
  if (-not (Test-Admin)) {
    Log 'relaunching as administrator (needed to enable WSL)'
    $argList = @('-NoExit', '-NoProfile', '-ExecutionPolicy', 'Bypass', '-File', "`"$PSCommandPath`"")
    if ($Distro) { $argList += @('-Distro', $Distro) }
    if ($Uninstall) { $argList += '-Uninstall' }
    if ($Yes) { $argList += '-Yes' }
    if ($RemoveWsl) { $argList += '-RemoveWsl' }
    Start-Process powershell -Verb RunAs -ArgumentList $argList
    return
  }

  if ($Uninstall) { Uninstall-Dotfiles; return }

  # 1. Git first: the package list lives in the repo
  Install-WingetPackage 'Git.Git'
  Update-SessionPath

  # 2. Windows-side clone (the wallpaper picker runs from here)
  if (Test-Path (Join-Path $WinClone '.git')) {
    Log "updating $WinClone"
    git -C $WinClone pull --ff-only
  } else {
    Log "cloning to $WinClone"
    git clone $RepoUrl $WinClone
  }

  # Windows apps from packages.yaml
  Install-YamlModule
  foreach ($p in Read-WindowsPackages (Join-Path $WinClone 'packages.yaml')) {
    if ($p.private -and -not (Test-PrivateOk $p.id $p.private)) { continue }
    Install-WingetPackage $p.id
  }
  Update-SessionPath
  Start-PowerToys

  # 3. YASB, from before 6.0.0
  Remove-YasbSetup

  # Wallpaper picker in the Start menu (Ctrl-Alt-W)
  Log 'Wallpapers: Start-menu shortcut, Ctrl-Alt-W'
  Install-WallpaperShortcut

  # 4. Windows Terminal creates settings.json on first launch; the Linux installer patches it
  $wtSettings = Join-Path $env:LOCALAPPDATA 'Packages\Microsoft.WindowsTerminal_8wekyb3d8bbwe\LocalState\settings.json'
  if (-not (Test-Path $wtSettings)) {
    Log 'opening Windows Terminal once to create its settings'
    Start-Process wt.exe
    for ($i = 0; $i -lt 30 -and -not (Test-Path $wtSettings); $i++) { Start-Sleep -Seconds 1 }
  }

  # 5. WSL2, with resume after reboot
  if (-not $Distro) {
    $choice = Get-WslDistroChoice
    if ($choice -and $choice.Pick) {
      $Distro = $choice.Pick
      Log "using $Distro (installed already; -Distro <name> for another)"
    } elseif ($choice -and $choice.Installed.Count) {
      $Distro = Select-Distro $choice.Installed
    } else {
      $Distro = Select-Distro
    }
  }
  if (-not (Test-WslReady)) {
    Log 'enabling WSL2'
    wsl --install --no-distribution
    $resume = "powershell -NoProfile -ExecutionPolicy Bypass -File `"$WinClone\windows\install.ps1`" -Distro $Distro"
    New-Item -Path $RunOnce -Force | Out-Null
    Set-ItemProperty -Path $RunOnce -Name 'dotfiles-install' -Value $resume
    Write-Host "`nReboot to finish enabling WSL. Setup continues after you sign in."
    if ((Read-Host 'Reboot now? [Y/n]') -notmatch '^[nN]') { Restart-Computer -Force }
    return
  }
  wsl --set-default-version 2 | Out-Null

  # 6. Distro: first launch asks for a Linux username and password
  if (-not (Test-DistroInstalled $Distro)) {
    Log "installing $Distro"
    Write-Host 'Create your Linux user when asked. When you reach a shell prompt, type: exit' -ForegroundColor Yellow
    wsl --install -d $Distro
    if (-not (Test-DistroInstalled $Distro)) { throw "$Distro did not install; re-run this script" }
  }

  # 6b. A network that re-signs HTTPS: the distro needs the root Windows trusts before it can clone
  Add-WslTlsRoot $Distro

  # 7. Inside WSL: clone (or update) and run the Linux installer (asks for your sudo password)
  Log "running install.cmd in $Distro"
  $bash = 'set -e; command -v git >/dev/null && command -v curl >/dev/null || { sudo apt-get update -qq && sudo apt-get install -y -qq git curl; }; ' +
          "[ -e ~/dotfiles ] || { [ -d $WslClone/.git ] || git clone $RepoUrl $WslClone; ln -sfn $WslClone ~/dotfiles; }; " +
          'git -C ~/dotfiles pull --ff-only; ~/dotfiles/install.cmd'
  wsl -d $Distro --cd ~ -e bash -lc $bash
  if ($LASTEXITCODE -ne 0) { throw "install.cmd failed in $Distro (exit $LASTEXITCODE); fix and re-run" }

  Log "done. Opening $Distro in Windows Terminal"
  Start-Process wt.exe -ArgumentList "wsl.exe -d $Distro"
}

# Dot-sourcing (tests) loads the functions without running anything
if ($MyInvocation.InvocationName -ne '.') { Main }
