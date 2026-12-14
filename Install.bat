@echo off
rem Control Station installer: double-click this. It installs for the current Windows user (no admin needed).
powershell -NoProfile -ExecutionPolicy Bypass -File "%~dp0install.ps1"
echo.
pause
