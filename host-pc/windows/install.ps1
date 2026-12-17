<#
  Atalaya OS Host para Windows: instalador (beta, todavía sin probar en un Windows real).

  Ejecútalo UNA vez desde PowerShell "como administrador", parado en la carpeta del proyecto:
      Set-ExecutionPolicy -Scope Process Bypass
      .\windows\install.ps1

  Qué hace:
    1. Python 3.12 (winget, paquete oficial Python.Python.3.12) si no hay `py`/`python`.
    2. FFmpeg (winget Gyan.FFmpeg, la compilación "full" enlazada desde ffmpeg.org; trae ddagrab y h264_nvenc).
    3. Copia el host a %LOCALAPPDATA%\Programs\AtalayaOS y crea un venv con cryptography + zeroconf (PyPI).
    4. Tarea programada "Atalaya OS Host" al iniciar sesión, como tu usuario (sin privilegios elevados).
    5. Firewall: TCP 47700 entrante solo desde la red local (LocalSubnet) y 100.64.0.0/10 (Tailscale);
       UDP 5353 (Bonjour) solo desde la red local y solo para el python del host.
  Desinstalar: .\windows\uninstall.ps1
#>
[CmdletBinding()]
param(
    [string]$InstallDir = (Join-Path $env:LOCALAPPDATA "Programs\AtalayaOS"),
    [string]$User = "$env:USERDOMAIN\$env:USERNAME",
    [switch]$NoMdnsRule
)
$ErrorActionPreference = "Stop"

$principal = New-Object Security.Principal.WindowsPrincipal([Security.Principal.WindowsIdentity]::GetCurrent())
if (-not $principal.IsInRole([Security.Principal.WindowsBuiltInRole]::Administrator)) {
    throw "Ejecuta este script en PowerShell como administrador."
}
$Source = Split-Path -Parent $PSScriptRoot
if (-not (Test-Path (Join-Path $Source "atalaya_host\__main__.py"))) { throw "No encuentro atalaya_host junto a este script." }

function Refresh-Path {
    $env:Path = [Environment]::GetEnvironmentVariable("Path", "Machine") + ";" + [Environment]::GetEnvironmentVariable("Path", "User")
}

# --- 1. Python -------------------------------------------------------------------------------
function Find-Python {
    # Returns @(exe, extra args...) for a Python >= 3.10, or $null.
    foreach ($c in @(@("py", "-3"), @("python"))) {
        $exe = $c[0]; $extra = @($c | Select-Object -Skip 1)
        if (Get-Command $exe -ErrorAction SilentlyContinue) {
            try {
                $v = & $exe @extra -c "import sys; print(sys.version_info >= (3, 10))" 2>$null
                if ($v -eq "True") { return ,$c }
            } catch { }
        }
    }
    return $null
}
$py = Find-Python
if (-not $py) {
    Write-Host "Instalando Python 3.12 con winget..."
    winget install --id Python.Python.3.12 -e --source winget --scope machine --silent --accept-package-agreements --accept-source-agreements
    Refresh-Path
    $py = Find-Python
    if (-not $py) { throw "Python no quedó disponible; abre una consola nueva y vuelve a ejecutar el script." }
}
Write-Host "Python: $($py -join ' ')"

# --- 2. FFmpeg -------------------------------------------------------------------------------
$ffmpeg = (Get-Command ffmpeg -ErrorAction SilentlyContinue).Source
if (-not $ffmpeg) {
    Write-Host "Instalando FFmpeg (Gyan.FFmpeg) con winget..."
    winget install --id Gyan.FFmpeg -e --source winget --silent --accept-package-agreements --accept-source-agreements
    Refresh-Path
    $ffmpeg = (Get-Command ffmpeg -ErrorAction SilentlyContinue).Source
    if (-not $ffmpeg) {
        $ffmpeg = Get-ChildItem "$env:LOCALAPPDATA\Microsoft\WinGet\Packages\Gyan.FFmpeg*" -Recurse -Filter ffmpeg.exe -ErrorAction SilentlyContinue |
            Select-Object -First 1 -ExpandProperty FullName
    }
    if (-not $ffmpeg) { throw "No encuentro ffmpeg.exe después de instalarlo." }
}
$filters = & $ffmpeg -hide_banner -filters 2>$null | Out-String
$encoders = & $ffmpeg -hide_banner -encoders 2>$null | Out-String
if ($filters -notmatch "ddagrab") { Write-Warning "Este ffmpeg no trae ddagrab (hace falta FFmpeg 6+ 'full')." }
if ($encoders -notmatch "h264_nvenc") { Write-Warning "Este ffmpeg no trae h264_nvenc." }
Write-Host "FFmpeg: $ffmpeg"

# --- 3. Copia + venv -------------------------------------------------------------------------
New-Item -ItemType Directory -Force -Path $InstallDir | Out-Null
Copy-Item -Recurse -Force (Join-Path $Source "atalaya_host") $InstallDir
Copy-Item -Force (Join-Path $Source "requirements.txt"), (Join-Path $Source "README.md") $InstallDir
$pyExtra = @($py | Select-Object -Skip 1)
& $py[0] @pyExtra -m venv (Join-Path $InstallDir ".venv")
$venvPy = Join-Path $InstallDir ".venv\Scripts\python.exe"
$venvPyw = Join-Path $InstallDir ".venv\Scripts\pythonw.exe"
& $venvPy -m pip install --upgrade pip --quiet
& $venvPy -m pip install --quiet -r (Join-Path $InstallDir "requirements.txt")
[Environment]::SetEnvironmentVariable("ATALAYA_FFMPEG", $ffmpeg, "User")

# --- 4. Tarea programada ---------------------------------------------------------------------
$taskName = "Atalaya OS Host"
$logDir = Join-Path $env:APPDATA "AtalayaOS"
New-Item -ItemType Directory -Force -Path $logDir | Out-Null
$action = New-ScheduledTaskAction -Execute $venvPyw -WorkingDirectory $InstallDir `
    -Argument "-m atalaya_host run --log-file `"$logDir\host.log`""
$trigger = New-ScheduledTaskTrigger -AtLogOn -User $User
$taskPrincipal = New-ScheduledTaskPrincipal -UserId $User -LogonType Interactive -RunLevel Limited
$settings = New-ScheduledTaskSettingsSet -ExecutionTimeLimit ([TimeSpan]::Zero) -RestartCount 5 `
    -RestartInterval (New-TimeSpan -Minutes 1) -AllowStartIfOnBatteries -DontStopIfGoingOnBatteries -MultipleInstances IgnoreNew
$task = New-ScheduledTask -Action $action -Trigger $trigger -Principal $taskPrincipal -Settings $settings `
    -Description "Atalaya: transmite esta PC al iPhone / TV"
Register-ScheduledTask -TaskName $taskName -InputObject $task -Force | Out-Null

# --- 5. Firewall -----------------------------------------------------------------------------
Get-NetFirewallRule -DisplayName "Atalaya OS Host*" -ErrorAction SilentlyContinue | Remove-NetFirewallRule
New-NetFirewallRule -DisplayName "Atalaya OS Host (TCP 47700)" -Direction Inbound -Action Allow -Protocol TCP `
    -LocalPort 47700 -RemoteAddress "LocalSubnet", "100.64.0.0/10" -Profile Any | Out-Null
if (-not $NoMdnsRule) {
    New-NetFirewallRule -DisplayName "Atalaya OS Host (Bonjour UDP 5353)" -Direction Inbound -Action Allow -Protocol UDP `
        -LocalPort 5353 -RemoteAddress "LocalSubnet" -Program $venvPyw -Profile Any | Out-Null
}

# Primera configuración y arranque
& $venvPy -m atalaya_host init-config | Out-Null
Start-ScheduledTask -TaskName $taskName
Start-Sleep -Seconds 3
Write-Host ""
Write-Host "Listo. Atalaya OS Host corre al iniciar sesión."
& $venvPy -m atalaya_host info
Write-Host "Log: $logDir\host.log    Código de emparejamiento: $logDir\pairing-code.txt (o la notificación)"
