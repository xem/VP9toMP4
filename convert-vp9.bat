@echo off
setlocal
powershell -NoProfile -ExecutionPolicy Bypass -File "%~dp0convert-vp9.ps1"
pause
