@echo off
setlocal
cd /d "%~dp0"
echo Lanzando instalador Skyrim Together But Better...
powershell -NoProfile -ExecutionPolicy Bypass -File "%~dp0Install-SkyrimTogetherButBetter.ps1"
set ERR=%ERRORLEVEL%
if not "%ERR%"=="0" (
  echo.
  echo ERROR: el instalador termino con codigo %ERR%.
  pause
)
exit /b %ERR%
