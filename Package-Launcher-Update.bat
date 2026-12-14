@echo off
setlocal
powershell -NoProfile -ExecutionPolicy Bypass -File "%~dp0Package-ButterCreme-Release.ps1" -LauncherOnly %*
exit /b %ERRORLEVEL%
