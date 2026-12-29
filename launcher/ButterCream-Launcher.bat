@echo off
setlocal EnableExtensions
call "%~dp0bin\launcher.bat" %*
exit /b %ERRORLEVEL%
