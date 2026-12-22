@echo off
setlocal
powershell -NoProfile -ExecutionPolicy Bypass -File "%~dp0Package-ButterCream-Release.ps1" -LauncherOnly %*
exit /b %ERRORLEVEL%
