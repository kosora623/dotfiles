#Requires -Version 7
<#
.SYNOPSIS
  最近の Windows のエラー・不具合を、AI（Claude など）に渡して読ませる用の Markdown にまとめる。
  読み取りのみで、何も変更しない。

.EXAMPLE
  pwsh -File .\Get-RecentIssues.ps1                 # 直近 7 日 → ~\issues-<日付>.md
  pwsh -File .\Get-RecentIssues.ps1 -Days 30
  pwsh -File .\Get-RecentIssues.ps1 -Clipboard      # ファイルに加えてクリップボードにもコピー

  管理者でなくても動く（管理者で実行すると見られる情報が少し増える）。
  レポートにはユーザー名入りのパスが含まれることがあるので、公開の場には貼らないこと。
#>
[CmdletBinding()]
param(
    [int]$Days = 7,
    [string]$OutFile = (Join-Path $HOME ("issues-{0}.md" -f (Get-Date -Format 'yyyyMMdd-HHmm'))),
    [switch]$Clipboard
)

$since = (Get-Date).AddDays(-$Days)
$out = [System.Collections.Generic.List[string]]::new()
function Add-Line([string]$line = '') { $out.Add($line) }
function Add-Section([string]$title) { Add-Line; Add-Line "## $title"; Add-Line }
function Format-Time($t) { if ($t) { $t.ToString('yyyy-MM-dd HH:mm:ss') } else { '?' } }
function Format-Message([string]$text, [int]$max = 400) {
    if (-not $text) { return '(no message)' }
    $one = ($text -replace "\s*`r?`n\s*", ' / ').Trim()
    if ($one.Length -gt $max) { $one = $one.Substring(0, $max) + ' …' }
    return $one
}
function Get-RecentEvent([hashtable]$filter) {
    $filter['StartTime'] = $since
    try { @(Get-WinEvent -FilterHashtable $filter -ErrorAction Stop) } catch { @() }
}
function Get-Prop($e, [int]$i) { if ($e.Properties.Count -gt $i) { "$($e.Properties[$i].Value)" } else { '' } }

# ---------------------------------------------------------------- header
$os = Get-CimInstance Win32_OperatingSystem
$cs = Get-CimInstance Win32_ComputerSystem
$isAdmin = ([Security.Principal.WindowsPrincipal][Security.Principal.WindowsIdentity]::GetCurrent()).IsInRole(
    [Security.Principal.WindowsBuiltInRole]::Administrator)
Add-Line "# Windows issue report"
Add-Line
Add-Line "- generated: $(Format-Time (Get-Date))"
Add-Line "- range: last $Days days (since $(Format-Time $since))"
Add-Line "- os: $($os.Caption) $($os.Version) (build $($os.BuildNumber)), $($cs.Manufacturer) $($cs.Model)"
Add-Line "- last boot: $(Format-Time $os.LastBootUpTime) (uptime $([int]((Get-Date) - $os.LastBootUpTime).TotalHours) h)"
Add-Line ("- memory: {0:N1} GB free of {1:N1} GB" -f ($os.FreePhysicalMemory / 1MB), ($os.TotalVisibleMemorySize / 1MB))
Add-Line "- run as admin: $isAdmin"
Add-Line "- note: each list is newest first; 'x N' means the same event happened N times in the range"

# ---------------------------------------------------------------- 1. shutdown / BSOD
Add-Section "1. Unexpected shutdowns and blue screens"
$shutdown = @(
    Get-RecentEvent @{ LogName = 'System'; ProviderName = 'Microsoft-Windows-Kernel-Power'; Id = 41 }
    Get-RecentEvent @{ LogName = 'System'; ProviderName = 'EventLog'; Id = 6008 }
    Get-RecentEvent @{ LogName = 'System'; ProviderName = 'Microsoft-Windows-WER-SystemErrorReporting'; Id = 1001 }
) | Sort-Object TimeCreated -Descending
if ($shutdown.Count -eq 0) { Add-Line "none" }
foreach ($e in $shutdown) {
    $extra = if ($e.Id -eq 41) { " bugcheck=0x{0:X}" -f [int64](Get-Prop $e 0) } else { '' }
    Add-Line "- $(Format-Time $e.TimeCreated) | $($e.ProviderName) id=$($e.Id)$extra | $(Format-Message $e.Message 300)"
}

# ---------------------------------------------------------------- 2. app crashes / hangs
Add-Section "2. Application crashes (1000) and hangs (1002)"
$crash = @(
    Get-RecentEvent @{ LogName = 'Application'; ProviderName = 'Application Error'; Id = 1000 }
    Get-RecentEvent @{ LogName = 'Application'; ProviderName = 'Application Hang'; Id = 1002 }
)
if ($crash.Count -eq 0) { Add-Line "none" }
$crash | Group-Object { "$($_.Id)|$(Get-Prop $_ 0)|$(if ($_.Id -eq 1000) { "$(Get-Prop $_ 3)|$(Get-Prop $_ 6)" })" } |
    Sort-Object Count -Descending | ForEach-Object {
        $e = $_.Group | Sort-Object TimeCreated -Descending | Select-Object -First 1
        if ($e.Id -eq 1000) {
            Add-Line "- crash x $($_.Count) | app=$(Get-Prop $e 0) $(Get-Prop $e 1) | module=$(Get-Prop $e 3) $(Get-Prop $e 4) | exception=0x$(Get-Prop $e 6) offset=$(Get-Prop $e 7) | last=$(Format-Time $e.TimeCreated)"
        } else {
            Add-Line "- hang x $($_.Count) | app=$(Get-Prop $e 0) $(Get-Prop $e 1) | last=$(Format-Time $e.TimeCreated)"
        }
    }

# ---------------------------------------------------------------- 3. Windows Update
Add-Section "3. Windows Update failures (WindowsUpdateClient id=20)"
$wu = Get-RecentEvent @{ LogName = 'System'; ProviderName = 'Microsoft-Windows-WindowsUpdateClient'; Id = 20 }
if ($wu.Count -eq 0) { Add-Line "none" }
$wu | Sort-Object TimeCreated -Descending | Select-Object -First 15 | ForEach-Object {
    Add-Line "- $(Format-Time $_.TimeCreated) | $(Format-Message $_.Message 300)"
}

# ---------------------------------------------------------------- 4. disks
Add-Section "4. Disks and volumes"
Get-PhysicalDisk -ErrorAction SilentlyContinue | ForEach-Object {
    Add-Line "- disk: $($_.FriendlyName) | health=$($_.HealthStatus) | status=$($_.OperationalStatus -join ',') | media=$($_.MediaType) | bus=$($_.BusType)"
}
Get-Volume -ErrorAction SilentlyContinue | Where-Object { $_.DriveLetter -and $_.Size -gt 0 } | ForEach-Object {
    Add-Line ("- volume {0}: | fs={1} | free {2:N1} GB of {3:N1} GB ({4:N0}%) | health={5}" -f
        $_.DriveLetter, $_.FileSystemType, ($_.SizeRemaining / 1GB), ($_.Size / 1GB), ($_.SizeRemaining / $_.Size * 100), $_.HealthStatus)
}
$diskEvents = @(
    Get-RecentEvent @{ LogName = 'System'; ProviderName = 'disk'; Level = 1, 2, 3 }
    Get-RecentEvent @{ LogName = 'System'; ProviderName = 'Ntfs'; Level = 1, 2 }
    Get-RecentEvent @{ LogName = 'System'; ProviderName = 'stornvme'; Level = 1, 2, 3 }
)
if ($diskEvents.Count -eq 0) { Add-Line "- disk events: none" }
$diskEvents | Group-Object ProviderName, Id | ForEach-Object {
    $e = $_.Group | Sort-Object TimeCreated -Descending | Select-Object -First 1
    Add-Line "- disk event x $($_.Count) | $($e.ProviderName) id=$($e.Id) level=$($e.LevelDisplayName) | last=$(Format-Time $e.TimeCreated) | $(Format-Message $e.Message 300)"
}

# ---------------------------------------------------------------- 5. devices
Add-Section "5. Devices with problems (Device Manager)"
$devices = @(Get-PnpDevice -PresentOnly -ErrorAction SilentlyContinue | Where-Object { $_.Status -in 'Error', 'Degraded', 'Unknown' })
if ($devices.Count -eq 0) { Add-Line "none" }
foreach ($d in $devices) {
    $code = (Get-PnpDeviceProperty -InstanceId $d.InstanceId -KeyName 'DEVPKEY_Device_ProblemCode' -ErrorAction SilentlyContinue).Data
    Add-Line "- $($d.FriendlyName) | class=$($d.Class) | status=$($d.Status) | problemCode=$code | id=$($d.InstanceId)"
}

# ---------------------------------------------------------------- 6. services
Add-Section "6. Auto-start services that are not running (some are trigger-started and normal)"
$svc = @(Get-CimInstance Win32_Service -Filter "StartMode='Auto' AND State<>'Running'" -ErrorAction SilentlyContinue |
    Where-Object { -not $_.DelayedAutoStart })
if ($svc.Count -eq 0) { Add-Line "none" }
foreach ($s in $svc) { Add-Line "- $($s.Name) | $($s.DisplayName) | state=$($s.State) | exitCode=$($s.ExitCode)" }
$svcErr = Get-RecentEvent @{ LogName = 'System'; ProviderName = 'Service Control Manager'; Level = 1, 2 }
$svcErr | Group-Object Id, { Get-Prop $_ 0 } | Sort-Object Count -Descending | Select-Object -First 15 | ForEach-Object {
    $e = $_.Group | Sort-Object TimeCreated -Descending | Select-Object -First 1
    Add-Line "- scm error x $($_.Count) | id=$($e.Id) | last=$(Format-Time $e.TimeCreated) | $(Format-Message $e.Message 250)"
}

# ---------------------------------------------------------------- 7. Defender
Add-Section "7. Microsoft Defender detections"
$threats = @(Get-MpThreatDetection -ErrorAction SilentlyContinue | Where-Object { $_.InitialDetectionTime -ge $since })
if ($threats.Count -eq 0) { Add-Line "none" }
foreach ($t in $threats) {
    $name = (Get-MpThreat -ThreatID $t.ThreatID -ErrorAction SilentlyContinue).ThreatName
    Add-Line "- $(Format-Time $t.InitialDetectionTime) | $name | action=$($t.ActionSuccess) | $($t.Resources -join ', ')"
}

# ---------------------------------------------------------------- 8. other errors
Add-Section "8. Other errors and critical events (System + Application, grouped, top 30)"
$skip = @('Application Error', 'Application Hang', 'Microsoft-Windows-WindowsUpdateClient',
    'Microsoft-Windows-Kernel-Power', 'EventLog', 'disk', 'Ntfs', 'stornvme', 'Service Control Manager',
    'Microsoft-Windows-WER-SystemErrorReporting')
$errors = @(
    Get-RecentEvent @{ LogName = 'System'; Level = 1, 2 }
    Get-RecentEvent @{ LogName = 'Application'; Level = 1, 2 }
) | Where-Object { $_.ProviderName -notin $skip }
if ($errors.Count -eq 0) { Add-Line "none" }
$errors | Group-Object LogName, ProviderName, Id | Sort-Object Count -Descending | Select-Object -First 30 | ForEach-Object {
    $g = $_.Group | Sort-Object TimeCreated
    $e = $g[-1]
    Add-Line "- x $($_.Count) | $($e.LogName) / $($e.ProviderName) id=$($e.Id) level=$($e.LevelDisplayName) | first=$(Format-Time $g[0].TimeCreated) last=$(Format-Time $e.TimeCreated) | $(Format-Message $e.Message)"
}

# ---------------------------------------------------------------- write
$out | Out-File -FilePath $OutFile -Encoding utf8
if ($Clipboard) { $out -join "`n" | Set-Clipboard }
Write-Host "saved: $OutFile ($($out.Count) lines)$(if ($Clipboard) { ', copied to clipboard' })" -ForegroundColor Green
