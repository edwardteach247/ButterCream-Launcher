@echo off
setlocal EnableExtensions

set "_BC_BIN=%~dp0"
set "_BC_PS=%SystemRoot%\System32\WindowsPowerShell\v1.0\powershell.exe"
if not exist "%_BC_PS%" set "_BC_PS=powershell.exe"

rem Windows PowerShell 5.1 reads BOM-less UTF-8 .ps1 files with the system ANSI code page.
rem Restore UTF-8 BOM only on bin\*.ps1 files containing non-ASCII bytes before launch.
if exist "%_BC_BIN%launcher.ps1" "%_BC_PS%" -NoProfile -ExecutionPolicy Bypass -WindowStyle Hidden -Command "$bin=$env:_BC_BIN; foreach($f in Get-ChildItem -LiteralPath $bin -Filter '*.ps1' -File -ErrorAction SilentlyContinue){ try { $b=[IO.File]::ReadAllBytes($f.FullName); if($b.Length -ge 3 -and $b[0] -eq 0xEF -and $b[1] -eq 0xBB -and $b[2] -eq 0xBF){ continue }; $hi=$false; for($i=0;$i -lt $b.Length;$i++){ if($b[$i] -ge 0x80){ $hi=$true; break } }; if($hi){ $o=New-Object byte[] ($b.Length+3); $o[0]=0xEF;$o[1]=0xBB;$o[2]=0xBF; [Array]::Copy($b,0,$o,3,$b.Length); [IO.File]::WriteAllBytes($f.FullName,$o) } } catch {} }" 2>nul

if not "%~1"=="" goto :run_args

if exist "%~dp0splash.ps1" goto :launch_splash
if exist "%SystemRoot%\System32\conhost.exe" goto :launch_launcher_conhost
start "" /D "%~dp0.." "%_BC_PS%" -NoProfile -ExecutionPolicy Bypass -WindowStyle Hidden -STA -File "%~dp0launcher.ps1"
exit /b 0

:launch_launcher_conhost
start "" /D "%~dp0.." "%SystemRoot%\System32\conhost.exe" --headless "%_BC_PS%" -NoProfile -ExecutionPolicy Bypass -STA -File "%~dp0launcher.ps1"
exit /b 0

:launch_splash
if exist "%SystemRoot%\System32\conhost.exe" goto :launch_splash_conhost
start "" /D "%~dp0.." "%_BC_PS%" -NoProfile -ExecutionPolicy Bypass -WindowStyle Hidden -STA -File "%~dp0splash.ps1" -LaunchLauncher -InitialStatus "Opening ButterCream Launcher..."
exit /b 0

:launch_splash_conhost
start "" /D "%~dp0.." "%SystemRoot%\System32\conhost.exe" --headless "%_BC_PS%" -NoProfile -ExecutionPolicy Bypass -STA -File "%~dp0splash.ps1" -LaunchLauncher -InitialStatus "Opening ButterCream Launcher..."
exit /b 0

:run_args
"%_BC_PS%" -NoProfile -ExecutionPolicy Bypass -STA -File "%~dp0launcher.ps1" %*
exit /b %ERRORLEVEL%
