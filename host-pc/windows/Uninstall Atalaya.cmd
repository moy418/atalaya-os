@echo off
rem Removes the Atalaya OS host (keeps your pairing data unless you run uninstall.ps1 -Purge).
set "S=%~dp0uninstall.ps1"
if not exist "%S%" set "S=%~dp0windows\uninstall.ps1"
powershell -NoProfile -Command "Start-Process powershell -Verb RunAs -ArgumentList '-NoProfile','-ExecutionPolicy','Bypass','-NoExit','-File',('\"' + $env:S + '\"')"
