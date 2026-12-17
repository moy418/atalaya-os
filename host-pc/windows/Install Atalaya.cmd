@echo off
rem Atalaya OS host for Windows (beta): double-click to install. Windows asks for administrator permission once.
set "S=%~dp0install.ps1"
if not exist "%S%" set "S=%~dp0windows\install.ps1"
powershell -NoProfile -Command "Start-Process powershell -Verb RunAs -ArgumentList '-NoProfile','-ExecutionPolicy','Bypass','-NoExit','-File',('\"' + $env:S + '\"')"
