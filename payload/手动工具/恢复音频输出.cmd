@echo off
chcp 65001 >nul
echo === 恢复本机音频输出 ===
echo.
powershell -NoProfile -ExecutionPolicy Bypass -File "%ProgramData%\sunshine-lan-streaming\bin\Switch-AudioDevice.ps1" -Action Restore
echo.
echo 若不是你想要的结果，用下面这条看当前所有设备：
echo   powershell -NoProfile -ExecutionPolicy Bypass -File "%ProgramData%\sunshine-lan-streaming\bin\Switch-AudioDevice.ps1" -Action List
echo.
pause
