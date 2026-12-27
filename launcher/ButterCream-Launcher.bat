@echo off
setlocal EnableExtensions
set "_BC_BIN=%~dp0bin"
set "_BC_PS=%SystemRoot%\System32\WindowsPowerShell\v1.0\powershell.exe"
if not exist "%_BC_PS%" set "_BC_PS=powershell.exe"
if exist "%_BC_BIN%\launcher.ps1" "%_BC_PS%" -NoProfile -ExecutionPolicy Bypass -WindowStyle Hidden -Command "$bin=$env:_BC_BIN; foreach($f in Get-ChildItem -LiteralPath $bin -Filter '*.ps1' -File -ErrorAction SilentlyContinue){ try { $b=[IO.File]::ReadAllBytes($f.FullName); if($b.Length -ge 3 -and $b[0] -eq 0xEF -and $b[1] -eq 0xBB -and $b[2] -eq 0xBF){ continue }; $hi=$false; for($i=0;$i -lt $b.Length;$i++){ if($b[$i] -ge 0x80){ $hi=$true; break } }; if($hi){ $o=New-Object byte[] ($b.Length+3); $o[0]=0xEF;$o[1]=0xBB;$o[2]=0xBF; [Array]::Copy($b,0,$o,3,$b.Length); [IO.File]::WriteAllBytes($f.FullName,$o) } } catch {} }" 2>nul
call "%~dp0bin\launcher.bat" %*
exit /b %ERRORLEVEL%
