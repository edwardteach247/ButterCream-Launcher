@echo off
setlocal EnableExtensions
powershell.exe -NoProfile -ExecutionPolicy Bypass -File "%~dp0Release-Launcher.ps1" %*
exit /b %ERRORLEVEL%
