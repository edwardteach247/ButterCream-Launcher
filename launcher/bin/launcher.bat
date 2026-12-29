@echo off
setlocal EnableExtensions

set "_BC_BIN=%~dp0"
set "_BC_PS=%SystemRoot%\System32\WindowsPowerShell\v1.0\powershell.exe"
if not exist "%_BC_PS%" set "_BC_PS=powershell.exe"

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
