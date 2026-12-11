@echo off
setlocal EnableExtensions
title Package ButterCreme FullNative Release

set "NO_PAUSE=0"
for %%A in (%*) do (
  if /I "%%~A"=="-NoPause" set "NO_PAUSE=1"
  if /I "%%~A"=="--no-pause" set "NO_PAUSE=1"
)

powershell.exe -NoProfile -ExecutionPolicy Bypass -File "%~dp0Package-ButterCreme-FullNative.ps1" %*
set "RC=%ERRORLEVEL%"

if not "%RC%"=="0" (
  echo.
  echo ====================================================================
  echo  Packaging FAILED with exit code %RC%.
  echo ====================================================================
  if "%NO_PAUSE%"=="0" pause
  exit /b %RC%
)

if "%NO_PAUSE%"=="0" (
  echo.
  pause
)
exit /b 0
