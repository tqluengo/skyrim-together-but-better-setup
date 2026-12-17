@echo off
setlocal
cd /d "%~dp0"
echo Lanzando desinstalador Skyrim Together But Better...
powershell -NoProfile -ExecutionPolicy Bypass -File "%~dp0Uninstall-SkyrimTogetherButBetter.ps1"
set ERR=%ERRORLEVEL%
if not "%ERR%"=="0" (
  echo.
  echo ERROR: el desinstalador termino con codigo %ERR%.
  pause
)
exit /b %ERR%
