@echo off
echo === Restore local audio output ===
echo.
powershell -NoProfile -ExecutionPolicy Bypass -File "%ProgramData%\sunshine-lan-streaming\bin\Switch-AudioDevice.ps1" -Action Restore
echo.
echo If that is not what you expect, list all playback devices:
echo   powershell -NoProfile -ExecutionPolicy Bypass -File "%ProgramData%\sunshine-lan-streaming\bin\Switch-AudioDevice.ps1" -Action List
echo.
pause
