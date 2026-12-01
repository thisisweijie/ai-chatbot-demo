@echo off
REM Double-click to run the full demo self-test (builds images the first time).
REM Add -SkipBuild after the script path below if the images are already built.
cd /d "%~dp0"
powershell -NoProfile -ExecutionPolicy Bypass -File "%~dp0scripts\selftest.ps1" %*
echo.
echo Results saved to "%~dp0selftest-results.txt"
pause
