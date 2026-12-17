<#
  Quita Atalaya OS Host de Windows (ejecutar como administrador). Conserva %APPDATA%\AtalayaOS
  (identidad y dispositivos emparejados) salvo que pases -Purge.
#>
[CmdletBinding()]
param(
    [string]$InstallDir = (Join-Path $env:LOCALAPPDATA "Programs\AtalayaOS"),
    [switch]$Purge
)
$ErrorActionPreference = "Continue"
Stop-ScheduledTask -TaskName "Atalaya OS Host" -ErrorAction SilentlyContinue
Unregister-ScheduledTask -TaskName "Atalaya OS Host" -Confirm:$false -ErrorAction SilentlyContinue
Get-Process pythonw, python -ErrorAction SilentlyContinue | Where-Object { $_.Path -like "$InstallDir*" } | Stop-Process -Force
Get-NetFirewallRule -DisplayName "Atalaya OS Host*" -ErrorAction SilentlyContinue | Remove-NetFirewallRule
Remove-Item -Recurse -Force $InstallDir -ErrorAction SilentlyContinue
[Environment]::SetEnvironmentVariable("ATALAYA_FFMPEG", $null, "User")
if ($Purge) { Remove-Item -Recurse -Force (Join-Path $env:APPDATA "AtalayaOS") -ErrorAction SilentlyContinue }
Write-Host "Atalaya OS Host desinstalado (Python y FFmpeg se quedan; quítalos con winget si quieres)."
