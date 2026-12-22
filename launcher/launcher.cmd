@echo off
rem launcher.cmd - show the ready-made list with fzf, then let launcher.ps1 open the pick
rem (cmd + fzf appear at once; starting pwsh first would cost about 0.3 s. See launcher.ps1)
setlocal
set "DIR=%LOCALAPPDATA%\kosora-launcher"
set "PICK=%DIR%\pick-%RANDOM%.txt"
if not exist "%DIR%\menu.txt" pwsh -NoProfile -File "%~dp0launcher.ps1" -Refresh

rem --tiebreak=index: among equally good matches, keep the list order (frequent first)
rem --expect: first output line is the key that ended fzf (empty for Enter)
fzf --ansi --delimiter "\t" --with-nth 1 --reverse --no-info --tiebreak=index --prompt "launch> " --expect ctrl-o --header "Enter: open   Ctrl+O: run as admin" < "%DIR%\menu.txt" > "%PICK%"
if errorlevel 1 (
  del "%PICK%"
  exit 0
)
pwsh -NoProfile -File "%~dp0launcher.ps1" -Open "%PICK%"
rem always exit 0 so Windows Terminal closes the window (Esc in fzf returns 130)
exit 0
