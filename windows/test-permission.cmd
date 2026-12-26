@echo off
powershell -NoProfile -ExecutionPolicy Bypass -File "%~dp0test.ps1" -Mode permission
pause
