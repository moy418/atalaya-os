# Instalar el host de Atalaya en Windows

> **Beta sin probar.** El host de Windows está escrito pero todavía no se prueba en una PC real. Puede tener
> detalles; por favor reporta lo que encuentres.

**Requisitos:** Windows 10 u 11, una cuenta de administrador para el instalador e internet (el instalador baja
Python 3.12 y FFmpeg con `winget`).

## Instalar

**Lo más fácil:** descarga `Atalaya-Windows-<versión>.zip` de [Releases](https://github.com/moy418/atalaya-os/releases),
descomprímelo, dale doble clic a **Install Atalaya.cmd** y acepta el permiso de administrador.

**Desde el código o a mano:** abre **PowerShell como administrador** en la carpeta `host-pc` y corre:

```powershell
Set-ExecutionPolicy -Scope Process Bypass
.\windows\install.ps1
```

Instala Python 3.12 y FFmpeg si faltan, copia el host a `%LOCALAPPDATA%\Programs\AtalayaOS`, crea una tarea
programada **"Atalaya OS Host"** que arranca cuando inicias sesión (como tu usuario, sin permisos de administrador) y
abre el firewall: TCP 47700 desde tu red local y Tailscale, UDP 5353 (Bonjour) desde tu red local.

## Emparejar un visor

La PC aparece en el visor como `<nombre> (Windows)`. Tócala; una notificación muestra el **código de 6 dígitos**
(también está en `%APPDATA%\AtalayaOS\pairing-code.txt`). Escríbelo en el visor.

## Qué funciona

Copia de la pantalla principal (todavía sin pantallas virtuales), teclado, mouse, portapapeles y audio, si todo sale
bien. El host escribe con distribución de teclado **US**: los acentos y la ñ llegan, pero algunos símbolos pueden caer
en otras teclas.

## Desinstalar

**Uninstall Atalaya.cmd** (en la misma carpeta), o `.\windows\uninstall.ps1` como administrador (agrega `-Purge`
para borrar también `%APPDATA%\AtalayaOS`).
