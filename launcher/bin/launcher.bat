@echo off
setlocal EnableExtensions

if "%~1"=="" (
  set "_BC_ENTRY=%~dp0launcher.ps1"
  if exist "%~dp0splash.ps1" set "_BC_ENTRY=%~dp0splash.ps1"
  if exist "%SystemRoot%\System32\conhost.exe" (
    if /I "%_BC_ENTRY%"=="%~dp0splash.ps1" (
      start "" "%SystemRoot%\System32\conhost.exe" --headless powershell.exe -NoProfile -ExecutionPolicy Bypass -STA -File "%_BC_ENTRY%" -LaunchLauncher -InitialStatus "Opening ButterCream Launcher..."
    ) else (
      start "" "%SystemRoot%\System32\conhost.exe" --headless powershell.exe -NoProfile -ExecutionPolicy Bypass -STA -File "%_BC_ENTRY%"
    )
  ) else (
    if /I "%_BC_ENTRY%"=="%~dp0splash.ps1" (
      start "" powershell.exe -NoProfile -ExecutionPolicy Bypass -WindowStyle Hidden -STA -File "%_BC_ENTRY%" -LaunchLauncher -InitialStatus "Opening ButterCream Launcher..."
    ) else (
      start "" powershell.exe -NoProfile -ExecutionPolicy Bypass -WindowStyle Hidden -STA -File "%_BC_ENTRY%"
    )
  )
  exit /b 0
)

powershell.exe -NoProfile -ExecutionPolicy Bypass -STA -File "%~dp0launcher.ps1" %*
exit /b %ERRORLEVEL%
