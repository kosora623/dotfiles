# launcher.ps1 - the part of the launcher that needs PowerShell
# GlazeWM: alt+space runs launcher.cmd in a floating Windows Terminal window (see glazewm/config.yaml).
#
# Kinds (the gray tag in front of each line; type it to narrow down, e.g. "dev "):
#   app   everything in the Start menu (desktop and Store apps) via shell:AppsFolder
#   dev   folders directly under $DevRoot -> opens pwsh there in a new Windows Terminal window
#   wifi  Wi-Fi networks this PC has joined before (netsh wlan profiles) -> connect
#   pwr   lock / sleep / sign out / restart / shut down (the last three ask first)
#
# Keys: Enter = open, Ctrl+O = run an app as administrator
#   (fzf has no Ctrl+Enter key, so Ctrl+O it is)
#
# Speed: launcher.cmd shows a ready-made list (menu.txt) with fzf, so no PowerShell starts before the list is on screen.
# This script runs only after something is picked:
#   pwsh -File launcher.ps1 -Open <file>   open what fzf wrote to <file>, then rebuild menu.txt in a hidden pwsh
#   pwsh -File launcher.ps1 -Refresh       rebuild menu.txt only
# So a new app / folder / network shows up the time after something is opened (or after -Refresh).
# Order: things you open often come first (history.txt, last 500 opens).

#Requires -Version 7
param([switch]$Refresh, [string]$Open)

$ErrorActionPreference = 'Stop'
$DevRoot = 'C:\DEV'
$dir     = Join-Path $env:LOCALAPPDATA 'kosora-launcher'
$menu    = Join-Path $dir 'menu.txt'
$history = Join-Path $dir 'history.txt'
$keep    = 500
# Start menu entries that are only uninstallers
$skipApp = 'アンインストール|uninstall'

# one line per item: "<tag> <name>`t<kind>`t<arg>"; fzf shows only the first field
$esc = [char]27
function Line([string]$kind, [string]$name, [string]$arg) {
  "$esc[90m$kind$esc[0m $name`t$kind`t$arg"
}

# Some Wi-Fi profile names are stored garbled: the SSID was UTF-8 (e.g. an iPhone's hotspot name)
# but Windows read its bytes as cp932 when it made the profile ("の" -> "縺ｮ").
# Undo that for display only; netsh still needs the stored name, so it stays as the arg.
$cp932 = [Text.Encoding]::GetEncoding(932)
$utf8Strict = [Text.UTF8Encoding]::new($false, $true)
function ConvertFrom-Mojibake([string]$s) {
  if ($s -notmatch '[^\x00-\x7F]') { return $s }
  try {
    $bytes = $cp932.GetBytes($s)
    if ($cp932.GetString($bytes) -ne $s) { return $s }   # not representable in cp932 -> not this kind of garbling
    $fixed = $utf8Strict.GetString($bytes)                # throws if the bytes are not valid UTF-8
    if ($fixed -ne $s -and $fixed -match '[\u3040-\u30FF\u3400-\u9FFF]') { return $fixed }
  } catch {
    return $s   # not valid UTF-8: some bytes were already lost when the profile was made
  }
  return $s
}

function Update-Menu {
  New-Item -ItemType Directory -Force $dir | Out-Null
  $items = [Collections.Generic.List[string]]::new()

  $apps = (New-Object -ComObject Shell.Application).NameSpace('shell:AppsFolder').Items() |
    ForEach-Object { "{0}`t{1}" -f $_.Name.Trim(), $_.Path } |
    Sort-Object -Unique
  foreach ($l in $apps) {
    $name, $id = $l -split "`t", 2
    if ($name -match $skipApp) { continue }
    $items.Add((Line 'app' $name $id))
  }

  if (Test-Path $DevRoot) {
    foreach ($d in Get-ChildItem -LiteralPath $DevRoot -Directory) {
      $items.Add((Line 'dev' $d.Name $d.FullName))
    }
  }

  # netsh prints in the console's OEM code page (932 on Japanese Windows), not UTF-8
  $saved = [Console]::OutputEncoding
  try {
    [Console]::OutputEncoding = [Text.Encoding]::GetEncoding([Globalization.CultureInfo]::CurrentCulture.TextInfo.OEMCodePage)
    # "    All User Profile     : name" (English) / "    すべてのユーザー プロファイル     : name" (Japanese)
    $wifi = netsh wlan show profiles 2>$null |
      Where-Object { $_ -match '^\s+\S.*\s:\s(.+)$' } |
      ForEach-Object { $Matches[1].Trim() } |
      Where-Object { $_ } |
      Sort-Object -Unique
  } catch {
    $wifi = @()   # no Wi-Fi adapter / WLAN service off
  } finally {
    [Console]::OutputEncoding = $saved
  }
  foreach ($ssid in $wifi) { $items.Add((Line 'wifi' (ConvertFrom-Mojibake $ssid) $ssid)) }

  $items.Add((Line 'pwr' 'ロック (lock)'              'lock'))
  $items.Add((Line 'pwr' 'スリープ (sleep)'           'sleep'))
  $items.Add((Line 'pwr' 'サインアウト (sign out)'    'signout'))
  $items.Add((Line 'pwr' '再起動 (restart)'           'restart'))
  $items.Add((Line 'pwr' 'シャットダウン (shut down)' 'shutdown'))

  # open counts from history -> often used first. History lines are "<kind>`t<arg>";
  # lines without a kind come from the app-only version and count as apps.
  $count = @{}
  if (Test-Path $history) {
    foreach ($h in [IO.File]::ReadAllLines($history)) {
      $key = if ($h.Contains("`t")) { $h } else { "app`t$h" }
      $count[$key] = 1 + [int]$count[$key]
    }
  }
  $sorted = $items | Sort-Object -Stable { -[int]$count[($_ -split "`t", 2)[1]] }

  # write to a temp file first so a launcher opened meanwhile never reads half a file.
  # The move fails while a launcher is showing the old list, so try again for a while
  $tmp = "$menu.$PID.tmp"
  [IO.File]::WriteAllLines($tmp, [string[]]@($sorted), [Text.UTF8Encoding]::new($false))
  for ($i = 1; ; $i++) {
    try { [IO.File]::Move($tmp, $menu, $true); break }
    catch {
      if ($i -ge 20) { Remove-Item $tmp; throw }
      Start-Sleep -Milliseconds 500
    }
  }
}

if ($Refresh) { Update-Menu; exit 0 }
if (-not $Open) { Write-Host 'usage: launcher.ps1 -Refresh | -Open <file>  (to open the launcher itself, run launcher.cmd)'; exit 1 }

# --expect: first line is the key that ended fzf ("" for Enter), second is the picked item
$key, $sel = [IO.File]::ReadAllLines($Open)[0, 1]
Remove-Item -LiteralPath $Open
if (-not $sel) { exit 0 }

# Ask before something that closes every app. Default (top line) is "no".
function Confirm-Power([string]$what) {
  $ans = 'no', 'yes' | fzf --reverse --no-info --height 5 --prompt "$what? "
  return $ans -eq 'yes'
}

function Invoke-Power([string]$what) {
  switch ($what) {
    'lock'     { rundll32.exe 'user32.dll,LockWorkStation' }
    # note: if hibernation is on (powercfg /hibernate on), this hibernates instead of sleeping
    'sleep'    { rundll32.exe 'powrprof.dll,SetSuspendState' '0,1,0' }
    'signout'  { if (Confirm-Power 'sign out') { shutdown.exe /l } }
    'restart'  { if (Confirm-Power 'restart')  { shutdown.exe /r /t 0 } }
    'shutdown' { if (Confirm-Power 'shut down') { shutdown.exe /s /t 0 } }
  }
}

$null, $kind, $arg = $sel -split "`t", 3
switch ($kind) {
  'app' {
    if ($key -eq 'ctrl-o') {
      # the same "Run as administrator" as the Start menu (Store apps don't have it)
      $item = (New-Object -ComObject Shell.Application).NameSpace('shell:AppsFolder').ParseName($arg)
      if ($item) { $item.InvokeVerb('runas') }
    } else {
      Start-Process explorer.exe "shell:AppsFolder\$arg"
    }
  }
  # -w new: a new window, not a tab in this launcher window (which is about to close)
  'dev'  { Start-Process wt -ArgumentList '-w', 'new', '-d', "`"$arg`"" }
  'wifi' { Start-Process netsh -WindowStyle Hidden -ArgumentList 'wlan', 'connect', "name=`"$arg`"" }
  'pwr'  { Invoke-Power $arg }
}

$old = if (Test-Path $history) { [IO.File]::ReadAllLines($history) } else { @() }
$new = @($old) + "$kind`t$arg" | Select-Object -Last $keep
[IO.File]::WriteAllLines($history, [string[]]$new, [Text.UTF8Encoding]::new($false))

# rebuild the list in the background so new apps / networks and the new order show up next time
Start-Process pwsh -WindowStyle Hidden -ArgumentList '-NoProfile', '-File', "`"$PSCommandPath`"", '-Refresh'
exit 0
