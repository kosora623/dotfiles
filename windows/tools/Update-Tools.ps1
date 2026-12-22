#Requires -Version 7
<#
.SYNOPSIS
  普段使う CLI ツールだけをまとめて更新し、残りの更新は一覧で見せる。
  プロファイルの up から呼ぶ（up / up -Check）。

  更新する:       packages\auto-update.txt の winget アプリと、scoop のアプリ全部
  一覧だけ見せる: それ以外の winget アプリと、mise の言語
                  （Python などを上げると、古い版を使っている venv や uv tool が動かなくなることがあるため）

.EXAMPLE
  pwsh -File .\Update-Tools.ps1 -Check    # 一覧だけ。アプリは更新しない
#>
[CmdletBinding()]
param([switch]$Check)

$noUpdate     = -1978335189   # 0x8A15002B: 更新なし
$notInstalled = -1978335212   # 0x8A150014: 入っていない

function Write-Section([string]$title) { Write-Host "`n== $title" -ForegroundColor Cyan }
function Test-Tool([string]$name) { [bool](Get-Command $name -ErrorAction SilentlyContinue) }

$failed = [System.Collections.Generic.List[string]]::new()

if (-not $Check) {
    $listFile = Join-Path $PSScriptRoot '..\..\packages\auto-update.txt'
    $ids = Get-Content $listFile -ErrorAction Stop | ForEach-Object Trim | Where-Object { $_ -and -not $_.StartsWith('#') }
    $starshipBefore = if (Test-Tool starship) { (starship --version) -join "`n" }

    if (Test-Tool winget) {
        Write-Section 'winget'
        foreach ($id in $ids) {
            $log = winget upgrade --id $id --exact --source winget --silent --disable-interactivity --accept-source-agreements --accept-package-agreements
            switch ($LASTEXITCODE) {
                0             { Write-Host "  更新  $id" -ForegroundColor Green }
                $noUpdate     { Write-Host "  最新  $id" -ForegroundColor DarkGray }
                $notInstalled { Write-Host "  なし  $id" -ForegroundColor DarkGray }
                default {
                    Write-Host ("  失敗  {0} (0x{1:X8})" -f $id, $_) -ForegroundColor Red
                    $log | Where-Object { $_.Trim() } | Select-Object -Last 3 | ForEach-Object { Write-Host "        $_" }
                    $failed.Add($id)
                }
            }
        }
    }

    # プロファイルは starship の初期化スクリプトをキャッシュしているので、版が変わったら作り直す
    if ($starshipBefore -and ((starship --version) -join "`n") -ne $starshipBefore) {
        if (Test-Tool Update-ShellCache) { Update-ShellCache }
        else { Write-Host '  starship が更新された。Update-ShellCache を実行すること' -ForegroundColor Yellow }
    }
}

if (Test-Tool scoop) {
    Write-Section 'scoop'
    scoop update
    if ($Check) { scoop status } else { scoop update '*' }
}

if (Test-Tool winget) {
    Write-Section $(if ($Check) { 'winget の更新一覧' } else { '残っている更新（上げるなら winget upgrade <ID>）' })
    winget upgrade --source winget --disable-interactivity --accept-source-agreements
}

if (Test-Tool mise) {
    Write-Section 'mise（上げるなら mise upgrade <名前>）'
    mise outdated
}

if ($failed.Count) {
    Write-Host "`n失敗: $($failed -join ', ')  開いているアプリを閉じて、もう一度 up を実行する" -ForegroundColor Yellow
}
